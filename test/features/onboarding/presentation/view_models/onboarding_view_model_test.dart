// 验证首次引导状态流转、模型摘要异步更新与完成保存行为。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/onboarding/domain/repositories/onboarding_repository.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';

import '../../../../support/memory_onboarding_repository.dart';

void main() {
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
