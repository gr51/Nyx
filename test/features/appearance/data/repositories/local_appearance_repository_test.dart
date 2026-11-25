// 验证全局外观只读冷恢复、原子保存、合并操作和失败恢复。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/data/repositories/local_appearance_repository.dart';
import 'package:nyx/features/appearance/data/services/appearance_atomic_file_writer.dart';
import 'package:nyx/features/appearance/data/services/appearance_defaults_mapper.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/repositories/appearance_repository.dart';

const initial = (
  mode: AppearanceMode.system,
  lightPreset: LightPresetId.parchment,
  darkPreset: DarkPresetId.indigoMist,
  layout: AppearanceLayout.novel,
  readingSize: 16.5,
  background: AppearanceBackground.plain,
  backgroundDim: 0.0,
  backgroundBlur: 0.0,
  bubbleRadius: 18.0,
  bubbleBlur: 0.0,
  bubbleMaxWidth: 310.0,
  messageSpacing: 12.0,
  bubbleAlignment: BubbleAlignment.bySpeaker,
  showAvatar: false,
  showName: true,
  lineHeight: null,
  readingFont: ReadingFont.system,
);

final class _MemoryRepository implements AppearanceRepository {
  _MemoryRepository(this.stored);
  AppearanceDefaults? stored;
  Completer<AppearanceDefaults?>? loading;
  bool failSave = false;
  int writes = 0;
  Completer<void>? publishing;
  @override
  Future<AppearanceDefaults?> load() => loading?.future ?? Future.value(stored);
  @override
  Future<void> save(AppearanceDefaults defaults) async {
    writes++;
    await publishing?.future;
    if (failSave) throw const FileSystemException('save failed');
    stored = defaults;
  }
}

final class _FailPublish extends AppearanceAtomicFileWriter {
  const _FailPublish();
  @override
  Future<void> publish(File staged, File destination) async {
    throw const FileSystemException('rename failed');
  }
}

void main() {
  test('默认构造仍兼容纯 widget 场景', () async {
    final controller = NyxAppearanceController();
    expect(controller.value.mode, ThemeMode.light);
    await controller.ready;
    expect(await controller.flush(), isTrue);
    controller.dispose();
  });

  test('加载中逐字段修改胜过旧存档，队列只落最新快照', () async {
    final repository = _MemoryRepository(null)
      ..loading = Completer<AppearanceDefaults?>();
    final controller = NyxAppearanceController(repository: repository);
    controller.setLayout(NyxLayoutMode.galgame);
    controller.setReadingSize(18.5);
    repository.loading!.complete(initial);
    await controller.ready;
    expect(controller.value.mode, ThemeMode.system);
    expect(controller.value.lightPreset, NyxTheme.parchment);
    expect(controller.value.layout, NyxLayoutMode.galgame);
    expect(controller.value.readingSize, 18.5);
    expect(await controller.flush(), isTrue);
    expect(repository.stored!.layout, AppearanceLayout.galgame);
    expect(repository.stored!.readingSize, 18.5);
    controller.dispose();
  });

  test('保存错误可观察、保留最新值且显式重试成功', () async {
    final repository = _MemoryRepository(null)..failSave = true;
    final controller = NyxAppearanceController(repository: repository);
    await controller.ready;
    controller.setMode(ThemeMode.dark);
    expect(await controller.flush(), isFalse);
    expect(controller.failure.value, AppearancePersistenceFailure.save);
    controller.setReadingSize(17.5);
    repository.failSave = false;
    expect(await controller.retrySave(), isTrue);
    expect(repository.stored!.mode, AppearanceMode.dark);
    expect(repository.stored!.readingSize, 17.5);
    expect(controller.failure.value, isNull);
    controller.dispose();
  });

  test('写入中的连续设置合并成最后一份待保存快照', () async {
    final repository = _MemoryRepository(initial)
      ..publishing = Completer<void>();
    final controller = NyxAppearanceController(repository: repository);
    await controller.ready;
    controller.setReadingSize(17);
    await Future<void>.delayed(Duration.zero);
    expect(repository.writes, 1);
    controller.setReadingSize(17.5);
    controller.setReadingSize(18);
    controller.setReadingSize(18.5);
    repository.publishing!.complete();
    expect(await controller.flush(), isTrue);
    expect(repository.writes, 2);
    expect(repository.stored!.readingSize, 18.5);
    controller.dispose();
  });

  test('IO 加载失败不变成空默认，恢复后合并未加载时的明确选择', () async {
    var failing = true;
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final base = LocalAppearanceRepository(
      documentsDirectory: () async => directory,
    );
    await base.save(initial);
    final repository = LocalAppearanceRepository(
      documentsDirectory: () async {
        if (failing) throw const FileSystemException('unavailable');
        return directory;
      },
    );
    final controller = NyxAppearanceController(repository: repository);
    await controller.ready;
    expect(controller.failure.value, AppearancePersistenceFailure.load);
    controller.setMode(ThemeMode.light);
    expect(await controller.flush(), isFalse);
    expect(await base.load(), initial);
    failing = false;
    expect(await controller.retrySave(), isTrue);
    expect(controller.value.mode, ThemeMode.light);
    expect(controller.value.layout, NyxLayoutMode.novel);
    expect((await base.load())!.mode, AppearanceMode.light);
    controller.dispose();
  });

  test('真实仓库二次冷构造恢复五项，正常读不触发保存或成功状态', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final repository = LocalAppearanceRepository(
      documentsDirectory: () async => directory,
    );
    final first = NyxAppearanceController(repository: repository);
    await first.ready;
    first.selectPreset(NyxTheme.parchment, Brightness.light);
    first.selectPreset(NyxTheme.indigoMist, Brightness.light);
    first.setMode(ThemeMode.system);
    first.setLayout(NyxLayoutMode.galgame);
    first.setReadingSize(18.5);
    expect(await first.flush(), isTrue);
    first.dispose();
    final second = NyxAppearanceController(repository: repository);
    var errors = 0;
    second.failure.addListener(() => errors++);
    await second.ready;
    expect(second.value.mode, ThemeMode.system);
    expect(second.value.lightPreset, NyxTheme.parchment);
    expect(second.value.darkPreset, NyxTheme.indigoMist);
    expect(second.value.layout, NyxLayoutMode.galgame);
    expect(second.value.readingSize, 18.5);
    expect(errors, 0);
    expect(second.failure.value, isNull);
    second.dispose();
  });

  test('缺失文档目录是 IO 失败而非空文档，不自动创建目录', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final missing = Directory.fromUri(directory.uri.resolve('missing/'));
    final repository = LocalAppearanceRepository(
      documentsDirectory: () async => missing,
    );
    await expectLater(repository.load(), throwsA(isA<FileSystemException>()));
    await expectLater(
      repository.save(initial),
      throwsA(isA<FileSystemException>()),
    );
    expect(await missing.exists(), isFalse);
  });

  test('未来版本恢复失败后不自动覆盖，显式安全重读仍保留旧字节', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(
      directory.uri.resolve(LocalAppearanceRepository.fileName),
    );
    await file.writeAsString('{"version":2}');
    final before = await file.readAsBytes();
    final controller = NyxAppearanceController(
      repository: LocalAppearanceRepository(
        documentsDirectory: () async => directory,
      ),
    );
    await controller.ready;
    expect(
      controller.failure.value,
      AppearancePersistenceFailure.invalidDocument,
    );
    controller.setMode(ThemeMode.dark);
    expect(await controller.flush(), isFalse);
    expect(await controller.retrySave(), isFalse);
    expect(await file.readAsBytes(), orderedEquals(before));
    controller.dispose();
  });

  test('只读缺失加载不创建路径，首次显式保存创建全局文件', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final repository = LocalAppearanceRepository(
      documentsDirectory: () async => directory,
    );
    expect(await repository.load(), isNull);
    expect(await directory.list().toList(), isEmpty);
    await repository.save(initial);
    expect(
      AppearanceDefaultsMapper.decode(
        await File.fromUri(
          directory.uri.resolve(LocalAppearanceRepository.fileName),
        ).readAsBytes(),
      ),
      initial,
    );
  });

  test('发布失败保留旧字节，后续显式重试可原子替换', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    addTearDown(() => directory.delete(recursive: true));
    final base = LocalAppearanceRepository(
      documentsDirectory: () async => directory,
    );
    await base.save(initial);
    final file = File.fromUri(
      directory.uri.resolve(LocalAppearanceRepository.fileName),
    );
    final old = await file.readAsBytes();
    final failing = LocalAppearanceRepository(
      documentsDirectory: () async => directory,
      atomicWriter: const _FailPublish(),
    );
    final next = (
      mode: AppearanceMode.dark,
      lightPreset: initial.lightPreset,
      darkPreset: initial.darkPreset,
      layout: initial.layout,
      readingSize: 18.0,
      background: AppearanceBackground.plain,
      backgroundDim: 0.0,
      backgroundBlur: 0.0,
      bubbleRadius: 18.0,
      bubbleBlur: 0.0,
      bubbleMaxWidth: 310.0,
      messageSpacing: 12.0,
      bubbleAlignment: BubbleAlignment.bySpeaker,
      showAvatar: false,
      showName: true,
      lineHeight: null,
      readingFont: ReadingFont.system,
    );
    await expectLater(failing.save(next), throwsA(isA<FileSystemException>()));
    expect(await file.readAsBytes(), orderedEquals(old));
    await base.save(next);
    expect(await base.load(), next);
  });

  test('拒绝符号链接且原子发布失败不动原文件', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-appearance-');
    final outside = await Directory.systemTemp.createTemp(
      'nyx-appearance-outside-',
    );
    addTearDown(() async {
      await directory.delete(recursive: true);
      await outside.delete(recursive: true);
    });
    final target = File.fromUri(outside.uri.resolve('target'))
      ..writeAsStringSync('sentinel');
    final link = File.fromUri(
      directory.uri.resolve(LocalAppearanceRepository.fileName),
    );
    try {
      await Link(link.path).create(target.path);
    } on FileSystemException {
      return; // 当前平台/权限不支持创建符号链接。
    }
    await expectLater(
      LocalAppearanceRepository(documentsDirectory: () async => directory)
          .save(initial),
      throwsA(anything),
    );
    expect(await target.readAsString(), 'sentinel');
    expect(
      await FileSystemEntity.type(link.path, followLinks: false),
      FileSystemEntityType.link,
    );
  });
}
