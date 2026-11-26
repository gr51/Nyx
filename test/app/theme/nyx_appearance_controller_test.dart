// 验证外观写入者在备份冻结期间排空加载与串行保存，退役后拒绝旧缓存落盘。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/repositories/appearance_repository.dart';

final class _AppearanceStore implements AppearanceRepository {
  Completer<AppearanceDefaults?>? loading;
  Completer<void>? saveGate;
  Completer<void>? saveStarted;
  bool failLoad = false;
  bool failSave = false;
  final saved = <AppearanceDefaults>[];

  @override
  Future<AppearanceDefaults?> load() async {
    final result = await loading?.future;
    if (failLoad) {
      throw StateError('load failed');
    }
    return result;
  }

  @override
  Future<void> save(AppearanceDefaults defaults) async {
    saved.add(defaults);
    final started = saveStarted;
    if (started != null && !started.isCompleted) {
      started.complete();
    }
    await saveGate?.future;
    if (failSave) {
      throw StateError('save failed');
    }
  }
}

void main() {
  test('pause drains an active save and the latest accepted pending update', () async {
    final store = _AppearanceStore();
    final controller = NyxAppearanceController(repository: store);
    addTearDown(controller.dispose);
    await controller.ready;
    store.saveStarted = Completer<void>();
    store.saveGate = Completer<void>();
    controller.setMode(ThemeMode.dark);
    await store.saveStarted!.future;
    controller.setReadingSize(18);
    controller.pauseForBackup();
    controller.setMode(ThemeMode.system);
    expect(await controller.flush(), isFalse);
    var completed = false;
    final draining = controller.drainForBackup().then((_) { completed = true; });
    expect(completed, isFalse);
    store.saveGate!.complete();
    await draining;
    expect(store.saved.length, 2);
    expect(store.saved.last.readingSize, 18);
    expect(controller.value.mode, ThemeMode.dark);
    await controller.resumeAfterBackup();
    controller.setMode(ThemeMode.system);
    expect(await controller.flush(), isTrue);
    expect(store.saved.last.mode, AppearanceMode.system);
  });

  test('cold load plus accepted edits stabilize while frozen', () async {
    final store = _AppearanceStore()..loading = Completer<AppearanceDefaults?>();
    final controller = NyxAppearanceController(repository: store);
    addTearDown(controller.dispose);
    controller.setMode(ThemeMode.dark);
    controller.pauseForBackup();
    final draining = controller.drainForBackup();
    store.loading!.complete(null);
    await draining;
    expect(store.saved.single.mode, AppearanceMode.dark);
    controller.retireAfterRestore();
    expect(await controller.flush(), isFalse);
    await controller.resumeAfterBackup();
    controller.setMode(ThemeMode.light);
    expect(await controller.retrySave(), isFalse);
    controller.dispose();
    expect(store.saved.length, 1);
  });

  test('drain reports save failure and release permits explicit retry', () async {
    final store = _AppearanceStore();
    final controller = NyxAppearanceController(repository: store);
    addTearDown(controller.dispose);
    await controller.ready;
    store.failSave = true;
    controller.setMode(ThemeMode.dark);
    controller.pauseForBackup();
    await expectLater(controller.drainForBackup(), throwsStateError);
    expect(controller.failure.value, AppearancePersistenceFailure.save);
    await controller.resumeAfterBackup();
    store.failSave = false;
    expect(await controller.retrySave(), isTrue);
    expect(await controller.flush(), isTrue);
  });

  test('disposal cannot hide an accepted save from the registry drain', () async {
    final store = _AppearanceStore();
    final controller = NyxAppearanceController(repository: store);
    await controller.ready;
    store.saveStarted = Completer<void>();
    store.saveGate = Completer<void>();
    controller.setMode(ThemeMode.dark);
    await store.saveStarted!.future;
    controller.dispose();
    controller.pauseForBackup();
    var drained = false;
    final draining = controller.drainForBackup().then((_) { drained = true; });
    expect(drained, isFalse);
    store.saveGate!.complete();
    await draining;
    expect(store.saved.single.mode, AppearanceMode.dark);
    controller.retireAfterRestore();
    expect(await controller.flush(), isFalse);
  });

  test('freeze joins a retry load after initial readiness has failed', () async {
    final store = _AppearanceStore()..failLoad = true;
    final controller = NyxAppearanceController(repository: store);
    addTearDown(controller.dispose);
    await controller.ready;
    expect(controller.failure.value, AppearancePersistenceFailure.load);
    controller.setMode(ThemeMode.dark);
    store.failLoad = false;
    final loading = Completer<AppearanceDefaults?>();
    store.loading = loading;
    final retrying = controller.retrySave();
    controller.pauseForBackup();
    var drained = false;
    final draining = controller.drainForBackup().then((_) {
      drained = true;
    });
    expect(drained, isFalse);
    expect(store.saved, isEmpty);
    loading.complete(null);
    await retrying;
    await draining;
    expect(store.saved.single.mode, AppearanceMode.dark);
    expect(controller.failure.value, isNull);
    await controller.resumeAfterBackup();
  });
}
