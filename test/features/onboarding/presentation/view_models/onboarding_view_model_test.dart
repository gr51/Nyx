// 验证首次引导状态流转、模型摘要异步更新与完成保存行为。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';

import '../../../../support/memory_onboarding_repository.dart';

void main() {
  test('慢读取保持 loading，完成保存期间拒绝重入，重新打开不重复写入', () async {
    final read = Completer<bool>();
    final save = Completer<void>();
    final repository = _ControlledRepository(read.future, save.future);
    var loads = 0;
    final model = OnboardingViewModel(
      repository: repository,
      loadConfiguredModel: () async {
        loads++;
        return null;
      },
    );
    addTearDown(model.dispose);
    final loading = model.load();
    expect(model.phase, OnboardingPhase.loading);
    expect(loads, 0);
    read.complete(false);
    await loading;
    expect(model.phase, OnboardingPhase.welcome);
    final completing = model.complete();
    await model.complete();
    await model.load();
    model.reopen();
    expect(model.busy, isTrue);
    expect(model.phase, OnboardingPhase.welcome);
    expect(repository.saves, 1);
    save.complete();
    await completing;
    expect(model.phase, OnboardingPhase.complete);
    await model.complete();
    model.reopen();
    expect(model.phase, OnboardingPhase.welcome);
    await model.complete();
    expect(model.phase, OnboardingPhase.complete);
    expect(repository.saves, 1);
  });

  test('保存失败期间晚到的完成读取不能越过失败状态', () async {
    final read = Completer<bool>();
    final save = Completer<void>();
    final model = OnboardingViewModel(
      repository: _ControlledRepository(read.future, save.future),
      loadConfiguredModel: () async => null,
    );
    addTearDown(model.dispose);
    model.reopen();
    final loading = model.load();
    final completing = model.complete();
    read.complete(true);
    await loading;
    save.completeError(const FormatException('save failed'));
    await completing;
    expect(model.phase, OnboardingPhase.welcome);
    expect(model.error, contains('无法保存'));
  });

  test('模型摘要刷新清除旧失败状态，后发读取优先并支持清除目标', () async {
    final pending = <Completer<String?>>[];
    final model = OnboardingViewModel(
      repository: MemoryOnboardingRepository(),
      loadConfiguredModel: () {
        final read = Completer<String?>();
        pending.add(read);
        return read.future;
      },
    );
    addTearDown(model.dispose);
    await model.load();
    model.setConfiguredModel('旧模型');
    pending[0].complete('过时模型');
    await Future<void>.value();
    final failed = model.refreshModel();
    pending[1].completeError(const FormatException('offline'));
    await failed;
    expect(model.modelLoadFailed, isTrue);
    expect(model.modelId, isNull);
    final older = model.refreshModel();
    final newer = model.refreshModel();
    pending[3].complete('新模型');
    await newer;
    pending[2].complete('过时模型');
    await older;
    expect(model.modelId, '新模型');
    expect(model.modelLoadFailed, isFalse);
    final clearing = model.refreshModel();
    pending[4].complete(null);
    await clearing;
    expect(model.modelId, isNull);
  });

  test('设置失败后可再次打开，销毁后完成保存与模型读取不通知', () async {
    final save = Completer<void>();
    final read = Completer<String?>();
    final repository = _ControlledRepository(Future.value(false), save.future);
    final model = OnboardingViewModel(
      repository: repository,
      loadConfiguredModel: () => read.future,
    );
    await model.load();
    await model.runSetup(() async => throw const FormatException('unavailable'));
    expect(model.busy, isFalse);
    expect(model.error, contains('无法打开设置'));
    await model.runSetup(() async {});
    expect(model.error, isNull);
    final completing = model.complete();
    var notifications = 0;
    model.addListener(() => notifications++);
    model.dispose();
    read.complete('late');
    save.complete();
    await completing;
    expect(notifications, 0);
  });

  test('new state shows welcome; saved state skips model loading', () async {
    final repository = MemoryOnboardingRepository();
    var modelLoads = 0;
    final model = OnboardingViewModel(
      repository: repository,
      loadConfiguredModel: () async {
        modelLoads++;
        return null;
      },
    );
    addTearDown(model.dispose);
    expect(model.phase, OnboardingPhase.loading);
    await model.load();
    await Future<void>.value();
    expect(model.phase, OnboardingPhase.welcome);
    expect(modelLoads, 1);
    await model.complete();
    expect(repository.completed, isTrue);
    final reopened = OnboardingViewModel(
      repository: repository,
      loadConfiguredModel: () async {
        modelLoads++;
        return null;
      },
    );
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.phase, OnboardingPhase.complete);
    expect(modelLoads, 1);
    expect(reopened.selectedCharacter, isNull);
    reopened.reopen();
    await reopened.complete();
    expect(repository.saveAttempts, 1);
  });

  test('saved model wins over an earlier delayed model read', () async {
    final loaded = Completer<String?>();
    final model = OnboardingViewModel(
      repository: MemoryOnboardingRepository(),
      loadConfiguredModel: () => loaded.future,
    );
    addTearDown(model.dispose);
    await model.load();
    expect(model.modelLoading, isTrue);
    model.setConfiguredModel('chosen-model');
    loaded.complete('old-model');
    await Future<void>.value();
    expect(model.modelId, 'chosen-model');
    expect(model.modelLoading, isFalse);
  });

  test(
    'read and save failures stay recoverable without marking complete',
    () async {
      final repository = MemoryOnboardingRepository()
        ..failRead = true
        ..failSave = true;
      final model = OnboardingViewModel(
        repository: repository,
        loadConfiguredModel: () async =>
            throw const FormatException('load failed'),
      );
      addTearDown(model.dispose);
      await model.load();
      await Future<void>.value();
      expect(model.phase, OnboardingPhase.welcome);
      expect(model.error, contains('重新尝试'));
      expect(model.modelLoadFailed, isTrue);
      await model.complete();
      expect(model.phase, OnboardingPhase.welcome);
      expect(repository.completed, isFalse);
      expect(model.error, contains('请重试'));
      repository.failSave = false;
      await model.complete();
      expect(model.phase, OnboardingPhase.complete);
      expect(model.error, isNull);
    },
  );

  test(
    'setup and completion reject reentry and selection is explicit',
    () async {
      final repository = MemoryOnboardingRepository();
      final model = OnboardingViewModel(
        repository: repository,
        loadConfiguredModel: () async => null,
      );
      addTearDown(model.dispose);
      await model.load();
      final result = Completer<void>();
      var attempts = 0;
      final setup = model.runSetup(() {
        attempts++;
        return result.future;
      });
      await model.runSetup(() async => attempts++);
      await model.complete();
      expect(attempts, 1);
      expect(repository.saveAttempts, 0);
      const character = CharacterCard(
        id: 'test',
        name: '测试角色',
        description: '',
        tags: [],
        openingMessage: '测试开场',
      );
      model.selectCharacter(character);
      expect(model.selectedCharacter, same(character));
      result.complete();
      await setup;
      expect(model.busy, isFalse);
      await model.complete();
      expect(repository.saveAttempts, 1);
    },
  );

  test('late startup result does not notify after disposal', () async {
    final result = Completer<bool>();
    final model = OnboardingViewModel(
      repository: _DelayedRepository(result.future),
      loadConfiguredModel: () async => null,
    );
    var updates = 0;
    model.addListener(() => updates++);
    final loading = model.load();
    model.dispose();
    result.complete(false);
    await loading;
    expect(updates, 0);
  });
}

final class _DelayedRepository implements OnboardingRepository {
  _DelayedRepository(this.result);
  final Future<bool> result;
  @override
  Future<bool> hasCompleted() => result;
  @override
  Future<void> markCompleted() async {}
}

final class _ControlledRepository implements OnboardingRepository {
  _ControlledRepository(this.read, this.save);
  final Future<bool> read;
  final Future<void> save;
  int saves = 0;
  @override
  Future<bool> hasCompleted() => read;
  @override
  Future<void> markCompleted() {
    saves++;
    return save;
  }
}
