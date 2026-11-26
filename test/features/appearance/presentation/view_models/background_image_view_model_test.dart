// 验证背景图控制器在备份冻结期间等待异步读写并屏蔽迟到状态回写。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';

final class _Images implements BackgroundImageRepository {
  Completer<BackgroundImageSelection>? loadBarrier;
  Completer<BackgroundImageRef?>? pickBarrier;
  Completer<void>? saveBarrier;
  int saveAttempts = 0;
  bool failSave = false;
  BackgroundImageSelection stored = const BackgroundImageSelection.none();

  @override
  Future<BackgroundImageRef?> pickImage() =>
      pickBarrier?.future ?? Future<BackgroundImageRef?>.value(null);

  @override
  Future<Uint8List> loadImage(BackgroundImageRef asset) async => Uint8List(0);

  @override
  Future<BackgroundImageSelection> loadDefault() =>
      loadBarrier?.future ??
      Future<BackgroundImageSelection>.value(stored);

  @override
  Future<void> saveDefault(BackgroundImageSelection selection) async {
    saveAttempts++;
    await saveBarrier?.future;
    if (failSave) {
      throw StateError('save failed');
    }
    stored = selection;
  }
}

void main() {
  test('freeze rejects new selection and drain waits for accepted save', () async {
    final repository = _Images();
    final model = BackgroundImageViewModel(repository);
    await model.ready;
    final barrier = Completer<void>();
    repository.saveBarrier = barrier;
    final selecting = model.select(const BackgroundImageSelection.none());
    model.pauseForBackup();
    expect(await model.select(const BackgroundImageSelection.none()), isFalse);
    var drained = false;
    final drain = model.drainForBackup().then((_) => drained = true);
    expect(drained, isFalse);
    barrier.complete();
    expect(await selecting, isFalse);
    await drain;
    expect(repository.saveAttempts, 1);
    await model.resumeAfterBackup();
    model.dispose();
  });

  test('late load cannot update state after freeze', () async {
    final repository = _Images()
      ..loadBarrier = Completer<BackgroundImageSelection>();
    final model = BackgroundImageViewModel(repository);
    model.pauseForBackup();
    final drain = model.drainForBackup();
    repository.loadBarrier!.complete(const BackgroundImageSelection.none());
    await model.ready;
    await drain;
    expect(model.selection.asset, isNull);
    model.retireAfterRestore();
    model.dispose();
  });

  test('freeze drains an accepted image import and drops its late result', () async {
    final repository = _Images();
    final model = BackgroundImageViewModel(repository);
    await model.ready;
    final selected = Completer<BackgroundImageRef?>();
    repository.pickBarrier = selected;
    final picking = model.pickImage();
    model.pauseForBackup();
    final drain = model.drainForBackup();
    selected.complete(BackgroundImageRef('background-${'a' * 64}.png'));
    expect(await picking, isNull);
    await drain;
    model.dispose();
  });
  test('short snapshot resume reconciles an accepted late selection', () async {
    final repository = _Images();
    final model = BackgroundImageViewModel(repository);
    addTearDown(model.dispose);
    await model.ready;
    final gate = Completer<void>();
    repository.saveBarrier = gate;
    final asset = BackgroundImageRef('background-${'b' * 64}.png');
    final selecting = model.select(BackgroundImageSelection.image(asset));
    model.pauseForBackup();
    final draining = model.drainForBackup();
    gate.complete();
    expect(await selecting, isFalse);
    await draining;
    await model.resumeAfterBackup();
    expect(model.selection.asset, asset);
    expect(repository.saveAttempts, 1);
  });

  test('failed selection drain reports failure and resume reloads stable disk', () async {
    final repository = _Images()..failSave = true;
    final model = BackgroundImageViewModel(repository);
    addTearDown(model.dispose);
    await model.ready;
    final selecting = model.select(const BackgroundImageSelection.none());
    model.pauseForBackup();
    await expectLater(selecting, throwsA(isA<BackgroundImageException>().having(
      (failure) => failure.issue, 'issue', BackgroundImageIssue.storage,
    )));
    await expectLater(model.drainForBackup(), throwsStateError);
    await model.resumeAfterBackup();
    repository.failSave = false;
    expect(await model.select(const BackgroundImageSelection.none()), isTrue);
  });

  test('retired disposal never saves a late selection or starts another import', () async {
    final repository = _Images();
    final model = BackgroundImageViewModel(repository);
    await model.ready;
    final gate = Completer<void>();
    repository.saveBarrier = gate;
    final selecting = model.select(const BackgroundImageSelection.none());
    model.pauseForBackup();
    final draining = model.drainForBackup();
    var notifications = 0;
    model.addListener(() { notifications++; });
    model.dispose();
    gate.complete();
    expect(await selecting, isFalse);
    await draining;
    model.retireAfterRestore();
    await model.resumeAfterBackup();
    expect(await model.select(const BackgroundImageSelection.none()), isFalse);
    expect(await model.pickImage(), isNull);
    expect(repository.saveAttempts, 1);
    expect(notifications, 0);
  });

}
