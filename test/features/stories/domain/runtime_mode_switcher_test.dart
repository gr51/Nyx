// 验证运行模式推荐器的静态检查与模式切换器的检查点、回滚及冷恢复行为。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';
import 'package:nyx/features/stories/domain/services/runtime_mode_switcher.dart';

void main() {
  group('RuntimeModeRecommender', () {
    test('无酒馆扩展和卡脚本时推荐原生模式且仍要求用户确认', () {
      final rec = RuntimeModeRecommender.inspect();
      expect(rec.recommendedMode, ChatRuntimeMode.native);
      expect(rec.requiresUserConfirmation, isTrue);
      expect(rec.detectedStExtensions, isEmpty);
      expect(rec.detectedCardScripts, isFalse);
      expect(rec.reasons, isNotEmpty);
    });

    test('检测到活动酒馆扩展或角色卡脚本时仅做静态检查并推荐兼容模式', () {
      final rec = RuntimeModeRecommender.inspect(
        activeStExtensions: ['js-slash-runner', 'mag-var-update', 'js-slash-runner'],
        cardScriptMarkers: ['<script>alert(1)</script>'],
      );
      expect(rec.recommendedMode, ChatRuntimeMode.compatibility);
      expect(rec.requiresUserConfirmation, isTrue);
      expect(rec.detectedStExtensions, ['js-slash-runner', 'mag-var-update']);
      expect(rec.detectedCardScripts, isTrue);
      expect(rec.reasons.length, 2);
    });

    test('仅存在卡脚本标记时也推荐兼容模式并始终要求确认', () {
      final rec = RuntimeModeRecommender.inspect(hasCardScripts: true);
      expect(rec.recommendedMode, ChatRuntimeMode.compatibility);
      expect(rec.requiresUserConfirmation, isTrue);
      expect(rec.detectedCardScripts, isTrue);
    });
  });

  group('RuntimeModeSwitcher', () {
    test('完整往返 Native -> Compatibility -> Native -> Compatibility -> 冷恢复', () async {
      final adapter = InMemoryRuntimeSwitchAdapter();
      var clock = DateTime.utc(2026, 11, 27, 10, 0, 0);
      DateTime nextNow() {
        clock = clock.add(const Duration(seconds: 5));
        return clock;
      }

      final switcher = RuntimeModeSwitcher(
        initialState: RuntimeSwitchState(
          sessionId: 'session-alpha',
          activeMode: ChatRuntimeMode.native,
          sessionRevision: 10,
          enabledStExtensionIds: ['st-mvu', 'st-slash'],
          pausedStExtensionIds: ['st-mvu', 'st-slash'],
          preservedNativePluginIds: ['nyx-rules', 'nyx-slots'],
        ),
        adapter: adapter,
        now: nextNow,
      );

      // 1. Native -> Compatibility
      final toCompat1 = await switcher.switchTo(ChatRuntimeMode.compatibility);
      expect(toCompat1.succeeded, isTrue);
      expect(toCompat1.rolledBack, isFalse);
      expect(toCompat1.activeMode, ChatRuntimeMode.compatibility);
      expect(switcher.state.sessionRevision, 11);
      expect(switcher.state.activeStExtensionIds, ['st-mvu', 'st-slash']);
      expect(switcher.state.pausedStExtensionIds, isEmpty);
      expect(switcher.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);
      expect(adapter.phaseHistory, [
        RuntimeLifecyclePhase.freeze,
        RuntimeLifecyclePhase.commit,
        RuntimeLifecyclePhase.destroy,
        RuntimeLifecyclePhase.rebuild,
      ]);

      // 2. Compatibility -> Native (暂停 ST 扩展但保留启用意图，Nyx 原生插件保持活跃)
      adapter.phaseHistory.clear();
      final toNative = await switcher.switchTo(ChatRuntimeMode.native);
      expect(toNative.succeeded, isTrue);
      expect(toNative.activeMode, ChatRuntimeMode.native);
      expect(switcher.state.sessionRevision, 12);
      expect(switcher.state.activeStExtensionIds, isEmpty);
      expect(switcher.state.pausedStExtensionIds, ['st-mvu', 'st-slash']);
      expect(switcher.state.enabledStExtensionIds, ['st-mvu', 'st-slash']);
      expect(switcher.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);
      expect(toNative.checkpoint?.pausedStExtensionIds, ['st-mvu', 'st-slash']);
      expect(toNative.checkpoint?.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);

      // 3. Native -> Compatibility (恢复已暂停的 ST 扩展)
      final toCompat2 = await switcher.switchTo(ChatRuntimeMode.compatibility);
      expect(toCompat2.succeeded, isTrue);
      expect(toCompat2.activeMode, ChatRuntimeMode.compatibility);
      expect(switcher.state.sessionRevision, 13);
      expect(switcher.state.activeStExtensionIds, ['st-mvu', 'st-slash']);
      expect(switcher.state.pausedStExtensionIds, isEmpty);
      expect(switcher.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);

      // 4. Cold restore
      final persisted = switcher.state.toJson();
      final coldRestored = RuntimeModeSwitcher.coldRestore(persisted);
      expect(coldRestored.state.sessionId, 'session-alpha');
      expect(coldRestored.state.activeMode, ChatRuntimeMode.compatibility);
      expect(coldRestored.state.sessionRevision, 13);
      expect(coldRestored.state.activeStExtensionIds, ['st-mvu', 'st-slash']);
      expect(coldRestored.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);
      expect(coldRestored.state.lastCheckpoint, toCompat2.checkpoint);

      // Also verify cold restore from checkpoint into native mode
      final restoredNative = RuntimeModeSwitcher.coldRestoreFromCheckpoint(
        toNative.checkpoint!,
        enabledStExtensionIds: ['st-mvu', 'st-slash'],
      );
      expect(restoredNative.state.activeMode, ChatRuntimeMode.native);
      expect(restoredNative.state.pausedStExtensionIds, ['st-mvu', 'st-slash']);
      expect(restoredNative.state.activeStExtensionIds, isEmpty);
      expect(restoredNative.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);
    });

    test('生成进行中且未保存或取消时拒绝切换，结算后允许切换', () async {
      final switcher = RuntimeModeSwitcher(
        initialState: RuntimeSwitchState(
          sessionId: 'session-busy',
          activeMode: ChatRuntimeMode.native,
          sessionRevision: 3,
          preservedNativePluginIds: ['nyx-native-1'],
        ),
      );

      final blocked = await switcher.switchTo(
        ChatRuntimeMode.compatibility,
        isGenerating: true,
      );
      expect(blocked.succeeded, isFalse);
      expect(blocked.activeMode, ChatRuntimeMode.native);
      expect(blocked.rolledBack, isFalse);
      expect(blocked.failureReason, isNotNull);
      expect(switcher.state.sessionRevision, 3);

      final allowed = await switcher.switchTo(
        ChatRuntimeMode.compatibility,
        isGenerating: true,
        generationSettled: true,
      );
      expect(allowed.succeeded, isTrue);
      expect(allowed.activeMode, ChatRuntimeMode.compatibility);
      expect(switcher.state.sessionRevision, 4);
    });

    test('保存提交失败时停留在旧模式，不销毁旧运行态也不变更修订号', () async {
      final adapter = InMemoryRuntimeSwitchAdapter(
        onCommit: (_, _) async => throw StateError('disk full'),
      );
      final switcher = RuntimeModeSwitcher(
        initialState: RuntimeSwitchState(
          sessionId: 'session-commit-fail',
          activeMode: ChatRuntimeMode.native,
          sessionRevision: 7,
          enabledStExtensionIds: ['st-ext'],
          pausedStExtensionIds: ['st-ext'],
          preservedNativePluginIds: ['nyx-core'],
        ),
        adapter: adapter,
      );

      final result = await switcher.switchTo(ChatRuntimeMode.compatibility);
      expect(result.succeeded, isFalse);
      expect(result.activeMode, ChatRuntimeMode.native);
      expect(result.rolledBack, isFalse);
      expect(result.failureReason, contains('disk full'));
      expect(switcher.state.activeMode, ChatRuntimeMode.native);
      expect(switcher.state.sessionRevision, 7);
      expect(switcher.state.pausedStExtensionIds, ['st-ext']);
      expect(switcher.state.preservedNativePluginIds, ['nyx-core']);
      expect(adapter.phaseHistory, [
        RuntimeLifecyclePhase.freeze,
        RuntimeLifecyclePhase.commit,
      ]);
    });

    test('目标运行态启动失败时自动回滚到旧模式且不丢失插件意图与数据修订号', () async {
      final adapter = InMemoryRuntimeSwitchAdapter(
        onRebuild: (_, _) async => throw StateError('webview crash'),
      );
      final switcher = RuntimeModeSwitcher(
        initialState: RuntimeSwitchState(
          sessionId: 'session-startup-fail',
          activeMode: ChatRuntimeMode.compatibility,
          sessionRevision: 20,
          enabledStExtensionIds: ['st-mvu', 'st-shujuku'],
          activeStExtensionIds: ['st-mvu', 'st-shujuku'],
          preservedNativePluginIds: ['nyx-rules', 'nyx-slots'],
        ),
        adapter: adapter,
      );

      final result = await switcher.switchTo(ChatRuntimeMode.native);
      expect(result.succeeded, isFalse);
      expect(result.activeMode, ChatRuntimeMode.compatibility);
      expect(result.rolledBack, isTrue);
      expect(result.failureReason, contains('webview crash'));
      expect(switcher.state.activeMode, ChatRuntimeMode.compatibility);
      expect(switcher.state.sessionRevision, 20);
      expect(switcher.state.activeStExtensionIds, ['st-mvu', 'st-shujuku']);
      expect(switcher.state.pausedStExtensionIds, isEmpty);
      expect(switcher.state.preservedNativePluginIds, ['nyx-rules', 'nyx-slots']);
      expect(adapter.phaseHistory, [
        RuntimeLifecyclePhase.freeze,
        RuntimeLifecyclePhase.commit,
        RuntimeLifecyclePhase.destroy,
        RuntimeLifecyclePhase.rebuild,
        RuntimeLifecyclePhase.rollback,
      ]);
    });
  });
}
