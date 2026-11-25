// 验证插件私有状态按会话与包摘要隔离、串行合并、租约复核及损坏数据保护。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';

void main() {
  late Directory root;
  late LocalPluginSessionStateRepository repository;
  final first = PluginStateScope(
    sessionId: 'session-test-a',
    pluginId: 'draft_counter',
    digest: 'a' * 64,
  );
  final otherScopes = [
    PluginStateScope(
      sessionId: 'session-test-b',
      pluginId: 'draft_counter',
      digest: 'a' * 64,
    ),
    PluginStateScope(
      sessionId: 'session-test-a',
      pluginId: 'other_counter',
      digest: 'a' * 64,
    ),
    PluginStateScope(
      sessionId: 'session-test-a',
      pluginId: 'draft_counter',
      digest: 'b' * 64,
    ),
  ];

  Matcher issue(PluginStateIssue value) => throwsA(
    isA<PluginStateException>().having(
      (failure) => failure.issue,
      'issue',
      value,
    ),
  );

  setUp(() async {
    final job = Platform.environment['CLAUDE_JOB_DIR'];
    final temporary = job == null
        ? Directory.systemTemp
        : Directory('$job/tmp');
    root = await temporary.createTemp('nyx-plugin-state-test-');
    repository = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<File> seedFile() async {
    await repository.set(first, 'seed', 'ok', isCurrent: () => true);
    final stateDirectory = Directory.fromUri(
      root.uri.resolve('${LocalPluginSessionStateRepository.directoryName}/'),
    );
    return stateDirectory.listSync().whereType<File>().single;
  }

  test('空读不建目录，冷读及并行合并按会话、插件与精确摘要隔离', () async {
    expect(await repository.read(first), isEmpty);
    expect(root.listSync(), isEmpty);
    await Future.wait([
      repository.set(first, 'count', '1', isCurrent: () => true),
      repository.set(first, 'latest', 'draft', isCurrent: () => true),
      for (var i = 0; i < otherScopes.length; i++)
        repository.set(otherScopes[i], 'count', '$i', isCurrent: () => true),
    ]);

    final coldRepository = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
    );
    final restored = await coldRepository.read(first);
    expect(restored, {'count': '1', 'latest': 'draft'});
    expect(() => restored.clear(), throwsUnsupportedError);
    for (var i = 0; i < otherScopes.length; i++) {
      expect(await coldRepository.read(otherScopes[i]), {'count': '$i'});
    }
  });

  test('不同仓库实例的同一文件写入串行合并，后写覆盖同一键', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final delayed = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
      beforePublish: () async {
        entered.complete();
        await release.future;
      },
    );
    final initial = delayed.set(first, 'count', '1', isCurrent: () => true);
    await entered.future;
    final subsequent = repository.set(
      first,
      'count',
      '2',
      isCurrent: () => true,
    );
    release.complete();
    await Future.wait([initial, subsequent]);
    expect(await repository.read(first), {'count': '2'});
  });

  test('最终发布前租约失效时不发布、不残留暂存文件，原状态不变', () async {
    await repository.set(first, 'count', 'before', isCurrent: () => true);
    final entered = Completer<void>();
    final release = Completer<void>();
    var current = true;
    final delayed = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
      beforePublish: () async {
        entered.complete();
        await release.future;
      },
    );
    final write = delayed.set(
      first,
      'count',
      'after',
      isCurrent: () => current,
    );
    await entered.future;
    current = false;
    final rejected = expectLater(write, issue(PluginStateIssue.stale));
    release.complete();
    await rejected;
    expect(await repository.get(first, 'count'), 'before');
    expect(
      root
          .listSync(recursive: true)
          .where((entity) => entity.path.contains('.pending-')),
      isEmpty,
    );
    await repository.set(first, 'next', 'valid', isCurrent: () => true);
    expect(await repository.get(first, 'next'), 'valid');
  });

  test('坏 JSON、非整数版本及跨作用域文档拒绝读取和覆盖', () async {
    final file = await seedFile();
    final valid = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    for (final bytes in [
      utf8.encode('{broken'),
      utf8.encode(jsonEncode({...valid, 'version': 1.0})),
      utf8.encode(jsonEncode({...valid, 'sessionId': 'session-other'})),
      utf8.encode(jsonEncode({...valid, 'pluginId': 'other_plugin'})),
      utf8.encode(jsonEncode({...valid, 'digest': 'b' * 64})),
    ]) {
      await file.writeAsBytes(bytes, flush: true);
      await expectLater(
        repository.read(first),
        issue(PluginStateIssue.corrupt),
      );
      await expectLater(
        repository.set(first, 'other', 'value', isCurrent: () => true),
        issue(PluginStateIssue.corrupt),
      );
      expect(await file.readAsBytes(), bytes);
    }
  });

  test('键、值、键数量及文档字节越界时保留原文档', () async {
    final file = await seedFile();
    final before = await file.readAsBytes();
    for (final key in ['../escape', 'bad\n', 'a' * 129]) {
      await expectLater(
        repository.set(first, key, 'x', isCurrent: () => true),
        issue(PluginStateIssue.limit),
      );
    }
    await expectLater(
      repository.set(first, 'value', 'x' * 8193, isCurrent: () => true),
      issue(PluginStateIssue.limit),
    );
    expect(await file.readAsBytes(), before);
    final valid = jsonDecode(utf8.decode(before)) as Map<String, dynamic>;
    for (final values in [
      {for (var i = 0; i < 64; i++) 'k$i': 'x'},
      {for (var i = 0; i < 7; i++) 'k$i': 'x' * 8192},
    ]) {
      final bytes = utf8.encode(jsonEncode({...valid, 'values': values}));
      await file.writeAsBytes(bytes, flush: true);
      await expectLater(
        repository.set(first, 'new', 'x' * 8192, isCurrent: () => true),
        issue(PluginStateIssue.limit),
      );
      expect(await file.readAsBytes(), bytes);
    }
    final oversized = List<int>.filled(64 * 1024 + 1, 32);
    await file.writeAsBytes(oversized);
    await expectLater(repository.read(first), issue(PluginStateIssue.limit));
    await expectLater(
      repository.set(first, 'new', 'x', isCurrent: () => true),
      issue(PluginStateIssue.limit),
    );
    expect(await file.readAsBytes(), oversized);
  });

  test('发布前外部文档变化拒绝覆盖并清理暂存文件', () async {
    final file = await seedFile();
    final external = utf8.encode('{externally changed}');
    final concurrent = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
      beforePublish: () async {
        await file.writeAsBytes(external);
      },
    );
    await expectLater(
      concurrent.set(first, 'seed', 'new', isCurrent: () => true),
      issue(PluginStateIssue.unavailable),
    );
    expect(await file.readAsBytes(), external);
    expect(
      root
          .listSync(recursive: true)
          .where((entity) => entity.path.contains('.pending-')),
      isEmpty,
    );
  });

  test('发布前暂存文件被改写时拒绝发布并保留原状态', () async {
    final file = await seedFile();
    final before = await file.readAsBytes();
    final altered = LocalPluginSessionStateRepository(
      directoryProvider: () async => root,
      beforePublish: () async {
        final pending = root
            .listSync(recursive: true)
            .whereType<File>()
            .singleWhere((entry) => entry.path.contains('.pending-'));
        await pending.writeAsString('tampered');
      },
    );
    await expectLater(
      altered.set(first, 'seed', 'new', isCurrent: () => true),
      issue(PluginStateIssue.unavailable),
    );
    expect(await file.readAsBytes(), before);
    expect(
      root
          .listSync(recursive: true)
          .where((entity) => entity.path.contains('.pending-')),
      isEmpty,
    );
  });

  test('非法作用域、过期租约和被文件占用的根目录不写入', () async {
    for (final sessionId in ['../escape', 'session-test\n']) {
      expect(
        () => PluginStateScope(
          sessionId: sessionId,
          pluginId: 'draft_counter',
          digest: 'a' * 64,
        ),
        throwsFormatException,
      );
    }
    await expectLater(
      repository.set(first, 'key', 'value', isCurrent: () => false),
      issue(PluginStateIssue.stale),
    );
    expect(root.listSync(), isEmpty);
    final blocker = File.fromUri(
      root.uri.resolve(LocalPluginSessionStateRepository.directoryName),
    );
    await blocker.writeAsString('keep');
    await expectLater(
      repository.read(first),
      issue(PluginStateIssue.unavailable),
    );
    await expectLater(
      repository.set(first, 'key', 'value', isCurrent: () => true),
      issue(PluginStateIssue.unavailable),
    );
    expect(await blocker.readAsString(), 'keep');
  });
}
