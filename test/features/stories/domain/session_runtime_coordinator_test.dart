// 验证会话模式切换的持久化闭环、空闲门禁、失败回滚及两类插件意图保留。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_lifecycle_manager.dart';
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';
import 'package:nyx/features/stories/domain/repositories/session_runtime_repository.dart';
import 'package:nyx/features/stories/domain/services/session_runtime_coordinator.dart';
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';

const _session = 'session-runtime-test';

void main() {
  group('SessionRuntimeCoordinator', () {
    test('原生 → 兼容 → 原生 → 兼容 → 冷启动恢复完整持久化闭环', () async {
      final fixture = _Fixture();
      await fixture.coordinator.restore();
      expect(fixture.coordinator.state.activeMode, ChatRuntimeMode.native);
      expect(fixture.coordinator.state.pausedStExtensionIds, [
        'st-mvu',
        'st-jsr',
      ]);

      final first = await fixture.switchTo(ChatRuntimeMode.compatibility);
      expect(first.succeeded, isTrue);
      expect(fixture.events, [
        'freeze',
        'save:prepared',
        'destroy:native',
        'rebuild:compatibility',
        'save:committed',
      ]);
      final snapshot = _snapshot(10, '/chats/first');
      await fixture.coordinator.saveCompatibilitySnapshot(
        snapshot,
        modeRevision: 1,
      );
      fixture.events.clear();

      final second = await fixture.switchTo(ChatRuntimeMode.native);
      expect(second.succeeded, isTrue);
      expect(fixture.coordinator.state.sessionRevision, 2);
      expect(fixture.coordinator.state.activeStExtensionIds, isEmpty);
      expect(fixture.coordinator.state.pausedStExtensionIds, [
        'st-mvu',
        'st-jsr',
      ]);
      expect(fixture.coordinator.state.enabledStExtensionIds, [
        'st-mvu',
        'st-jsr',
      ]);
      expect(fixture.coordinator.compatibilitySnapshot, snapshot);
      // 退出旧挂载后的迟到回调不能覆盖恢复位置。
      await fixture.coordinator.saveCompatibilitySnapshot(
        _snapshot(99, '/stale'),
        modeRevision: 1,
      );
      expect(fixture.coordinator.compatibilitySnapshot, snapshot);

      final finalSnapshot = _snapshot(11, '/chats/resumed');
      final third = await fixture.switchTo(
        ChatRuntimeMode.compatibility,
        rebuild: (state, recovery) async {
          expect(recovery, snapshot);
          // 启动中的目标快照只能随最终提交一起落盘。
          await fixture.coordinator.saveCompatibilitySnapshot(
            finalSnapshot,
            modeRevision: state.sessionRevision,
          );
          final stored = await fixture.repository.load(_session);
          expect(stored!.record.committed.activeMode, ChatRuntimeMode.native);
          expect(
            stored.record.prepared!.activeMode,
            ChatRuntimeMode.compatibility,
          );
          expect(stored.record.compatibility, snapshot);
        },
      );
      expect(third.succeeded, isTrue);
      expect(fixture.coordinator.state.sessionRevision, 3);
      expect(fixture.coordinator.state.activeStExtensionIds, [
        'st-mvu',
        'st-jsr',
      ]);
      expect(fixture.coordinator.state.pausedStExtensionIds, isEmpty);

      final cold = SessionRuntimeCoordinator(
        sessionId: _session,
        repository: fixture.repository,
      );
      await cold.restore();
      expect(cold.state.toJson(), fixture.coordinator.state.toJson());
      expect(cold.compatibilitySnapshot, finalSnapshot);
      expect(cold.state.lastCheckpoint, third.checkpoint);
      expect(cold.state.preservedNativePluginIds, ['nyx-rules']);
      expect(cold.recommend().detectedCardScripts, isTrue);
      expect(
        (await fixture.repository.load(_session))!.record.prepared,
        isNull,
      );
      final loads = fixture.repository.loads;
      await cold.restore();
      expect(fixture.repository.loads, loads);
    });

    test('未恢复或未确认时拒绝切换且没有副作用', () async {
      final fixture = _Fixture();
      expect(
        (await fixture.switchTo(ChatRuntimeMode.compatibility)).succeeded,
        isFalse,
      );
      await fixture.coordinator.restore();
      expect(
        (await fixture.switchTo(
          ChatRuntimeMode.compatibility,
          confirmed: false,
        )).succeeded,
        isFalse,
      );
      expect(fixture.events, isEmpty);
    });

    for (final busyAt in [1, 2, 3]) {
      test('第 $busyAt 次空闲检查阻塞时不保存、不销毁旧运行态', () async {
        final fixture = _Fixture();
        await fixture.coordinator.restore();
        var checks = 0;
        final result = await fixture.switchTo(
          ChatRuntimeMode.compatibility,
          isIdle: () => ++checks < busyAt,
        );
        expect(result.succeeded, isFalse);
        expect(result.rolledBack, isFalse);
        expect(result.activeMode, ChatRuntimeMode.native);
        expect(checks, busyAt);
        expect(fixture.events, busyAt == 1 ? isEmpty : ['freeze']);
        expect(fixture.coordinator.state.sessionRevision, 0);
        expect(await fixture.repository.load(_session), isNull);
      });
    }

    test('切换期间拒绝重复切换和扩展变更，完成后可继续操作', () async {
      final fixture = _Fixture();
      await fixture.coordinator.restore();
      final entered = Completer<void>();
      final release = Completer<void>();
      final switching = fixture.switchTo(
        ChatRuntimeMode.compatibility,
        freeze: () async {
          entered.complete();
          await release.future;
        },
      );
      await entered.future;
      final blocked = await fixture.switchTo(ChatRuntimeMode.compatibility);
      expect(blocked.succeeded, isFalse);
      expect(blocked.failureReason, contains('正在进行中'));
      await expectLater(
        fixture.coordinator.setStExtensionEnabled('st-new', true),
        throwsStateError,
      );
      release.complete();
      expect((await switching).succeeded, isTrue);
      expect(
        (await fixture.switchTo(ChatRuntimeMode.native)).succeeded,
        isTrue,
      );
    });

    test('准备检查点保存失败时保留旧模式，重试可成功', () async {
      final fixture = _Fixture();
      await fixture.coordinator.restore();
      fixture.repository.failSaveAt = 1;
      final result = await fixture.switchTo(ChatRuntimeMode.compatibility);
      expect(result.succeeded, isFalse);
      expect(result.rolledBack, isFalse);
      expect(result.failureReason, contains('disk full'));
      expect(fixture.events, ['freeze', 'save:prepared']);
      expect(fixture.coordinator.state.activeMode, ChatRuntimeMode.native);
      expect(fixture.coordinator.state.sessionRevision, 0);
      expect(fixture.coordinator.state.pausedStExtensionIds, [
        'st-mvu',
        'st-jsr',
      ]);
      expect(await fixture.repository.load(_session), isNull);
      fixture.repository.failSaveAt = null;
      expect(
        (await fixture.switchTo(ChatRuntimeMode.compatibility)).succeeded,
        isTrue,
      );
    });

    for (final failFinalSave in [false, true]) {
      test('${failFinalSave ? '目标启动后的最终保存' : '目标启动'}失败时销毁目标并自动重建旧模式', () async {
        final fixture = _Fixture();
        await fixture.coordinator.restore();
        if (failFinalSave) fixture.repository.failSaveAt = 2;
        final result = await fixture.switchTo(
          ChatRuntimeMode.compatibility,
          rebuild: (state, _) async {
            if (state.activeMode == ChatRuntimeMode.compatibility) {
              await fixture.coordinator.saveCompatibilitySnapshot(
                _snapshot(1, '/uncommitted'),
                modeRevision: state.sessionRevision,
              );
              if (!failFinalSave) throw StateError('webview crash');
            }
          },
        );
        expect(result.succeeded, isFalse);
        expect(result.rolledBack, isTrue);
        expect(
          result.failureReason,
          contains(failFinalSave ? 'disk full' : 'webview crash'),
        );
        expect(fixture.events, [
          'freeze',
          'save:prepared',
          'destroy:native',
          'rebuild:compatibility',
          if (failFinalSave) 'save:committed',
          'destroy:compatibility',
          'rebuild:native',
        ]);
        expect(fixture.coordinator.state.activeMode, ChatRuntimeMode.native);
        expect(fixture.coordinator.state.sessionRevision, 0);
        expect(fixture.coordinator.compatibilitySnapshot, isNull);
        final stored = (await fixture.repository.load(_session))!.record;
        expect(stored.committed.activeMode, ChatRuntimeMode.native);
        expect(stored.prepared!.activeMode, ChatRuntimeMode.compatibility);
        final cold = SessionRuntimeCoordinator(
          sessionId: _session,
          repository: fixture.repository,
        );
        await cold.restore();
        expect(cold.state.activeMode, ChatRuntimeMode.native);
        expect(cold.state.sessionRevision, 0);
        expect(cold.compatibilitySnapshot, isNull);
        fixture.repository.failSaveAt = null;
        expect(
          (await fixture.switchTo(ChatRuntimeMode.compatibility)).succeeded,
          isTrue,
        );
      });
    }

    test('ST 扩展暂停保留启用意图，用户禁用的扩展不在切回时复活', () async {
      final fixture = _Fixture();
      await fixture.coordinator.restore();
      await fixture.switchTo(ChatRuntimeMode.compatibility);
      await fixture.coordinator.setStExtensionEnabled(
        'st-jsr',
        false,
        modeRevision: 1,
      );
      await fixture.coordinator.setStExtensionEnabled(
        'st-new',
        true,
        modeRevision: 1,
      );
      await fixture.switchTo(ChatRuntimeMode.native);
      expect(fixture.coordinator.state.enabledStExtensionIds, [
        'st-mvu',
        'st-new',
      ]);
      expect(fixture.coordinator.state.pausedStExtensionIds, [
        'st-mvu',
        'st-new',
      ]);
      expect(fixture.coordinator.state.activeStExtensionIds, isEmpty);
      await expectLater(
        fixture.coordinator.setStExtensionEnabled(
          'st-jsr',
          true,
          modeRevision: 1,
        ),
        throwsStateError,
      );
      await fixture.switchTo(ChatRuntimeMode.compatibility);
      expect(fixture.coordinator.state.activeStExtensionIds, [
        'st-mvu',
        'st-new',
      ]);
      expect(fixture.coordinator.state.pausedStExtensionIds, isEmpty);
    });

    test('兼容快照仅接受当前会话、当前模式修订和递增快照修订', () async {
      final fixture = _Fixture();
      await fixture.coordinator.restore();
      await fixture.switchTo(ChatRuntimeMode.compatibility);
      final snapshot = _snapshot(5, '/latest');
      await fixture.coordinator.saveCompatibilitySnapshot(
        snapshot,
        modeRevision: 1,
      );
      final saves = fixture.repository.saves;
      for (final revision in [4, 5]) {
        await fixture.coordinator.saveCompatibilitySnapshot(
          _snapshot(revision, '/stale'),
          modeRevision: 1,
        );
      }
      await fixture.coordinator.saveCompatibilitySnapshot(
        _snapshot(6, '/old-mount'),
        modeRevision: 0,
      );
      await expectLater(
        fixture.coordinator.saveCompatibilitySnapshot(
          StCompatRuntimeSnapshot(
            sessionId: 'session-other',
            lifecycleState: StCompatLifecycleState.running,
            activeRoute: '/',
            capturedAt: DateTime.utc(2026),
            revision: 7,
          ),
          modeRevision: 1,
        ),
        throwsFormatException,
      );
      expect(fixture.repository.saves, saves);
      expect(fixture.coordinator.compatibilitySnapshot, snapshot);
    });

    test('真实原生插件注册表跨模式保持实例、启用和禁用意图', () async {
      final bus = NyxEventBus();
      addTearDown(bus.dispose);
      final starts = <String>[];
      final registry = NyxPluginRuntimeRegistry(
        sessionId: _session,
        eventBus: bus,
        stateRepository: _UnusedPluginState(),
        ports: _UnusedPluginPorts(),
        startPlugin: (release, host) async => starts.add(host.pluginId),
      );
      addTearDown(registry.dispose);
      final lifecycle = PluginLifecycleManager(
        runtime: registry,
        appVersion: '1.0.0',
      );
      await lifecycle.install(_release('nyx-active'));
      await lifecycle.install(_release('nyx-disabled'), enabled: false);
      final active = lifecycle.snapshot.installations['nyx-active'];
      final disabled = lifecycle.snapshot.installations['nyx-disabled'];
      final fixture = _Fixture(pluginLifecycle: lifecycle);
      await fixture.coordinator.restore();
      for (final mode in [
        ChatRuntimeMode.compatibility,
        ChatRuntimeMode.native,
        ChatRuntimeMode.compatibility,
      ]) {
        expect((await fixture.switchTo(mode)).succeeded, isTrue);
        expect(lifecycle.snapshot.mode, mode);
        expect(lifecycle.statusOf('nyx-active'), PluginLifecycleStatus.active);
        expect(
          lifecycle.statusOf('nyx-disabled'),
          PluginLifecycleStatus.disabled,
        );
        expect(lifecycle.snapshot.installations['nyx-active'], same(active));
        expect(
          lifecycle.snapshot.installations['nyx-disabled'],
          same(disabled),
        );
        expect(registry.activePluginIds, {'nyx-active'});
        expect(
          fixture.coordinator.state.preservedNativePluginIds,
          unorderedEquals(['nyx-rules', 'nyx-active', 'nyx-disabled']),
        );
      }
      expect(starts, ['nyx-active']);
      final cold = SessionRuntimeCoordinator(
        sessionId: _session,
        repository: fixture.repository,
      );
      await cold.restore();
      expect(
        cold.state.preservedNativePluginIds,
        fixture.coordinator.state.preservedNativePluginIds,
      );
    });
  });
}

StCompatRuntimeSnapshot _snapshot(int revision, String route) =>
    StCompatRuntimeSnapshot(
      sessionId: _session,
      lifecycleState: StCompatLifecycleState.running,
      activeRoute: route,
      enabledExtensionIds: ['st-mvu', 'st-jsr'],
      capturedAt: DateTime.utc(2026, 11, 27),
      revision: revision,
    );

NyxPluginRelease _release(String id) => NyxPluginRelease(
  manifest: PluginManifestV2(
    id: id,
    name: id,
    version: '1.0.0',
    minAppVersion: '1.0.0',
  ),
  digest: 'a' * 64,
);

class _Fixture {
  _Fixture({PluginLifecycleManager? pluginLifecycle}) {
    repository = _RecordingRepository(events);
    coordinator = SessionRuntimeCoordinator(
      sessionId: _session,
      repository: repository,
      pluginLifecycle: pluginLifecycle,
      nativePluginIds: () => ['nyx-rules'],
      hasCardScripts: true,
      enabledStExtensionIds: ['st-mvu', 'st-jsr'],
      now: () => DateTime.utc(2026, 11, 27),
    );
  }
  final events = <String>[];
  late final _RecordingRepository repository;
  late final SessionRuntimeCoordinator coordinator;

  Future<RuntimeSwitchResult> switchTo(
    ChatRuntimeMode mode, {
    bool confirmed = true,
    bool Function()? isIdle,
    Future<void> Function()? freeze,
    RebuildSessionRuntime? rebuild,
  }) => coordinator.switchTo(
    mode,
    confirmed: confirmed,
    isIdle: isIdle ?? () => true,
    freeze: () async {
      events.add('freeze');
      await freeze?.call();
    },
    destroy: (state) async => events.add('destroy:${state.activeMode.name}'),
    rebuild: (state, snapshot) async {
      events.add('rebuild:${state.activeMode.name}');
      await rebuild?.call(state, snapshot);
    },
  );
}

class _RecordingRepository implements SessionRuntimeRepository {
  _RecordingRepository(this.events);
  final List<String> events;
  final _storage = InMemorySessionRuntimeRepository();
  int loads = 0;
  int saves = 0;
  int? failSaveAt;

  @override
  Future<({SessionRuntimeRecord record, int revision})?> load(
    String sessionId,
  ) {
    loads++;
    return _storage.load(sessionId);
  }

  @override
  Future<int> save(
    SessionRuntimeRecord record, {
    required int? expectedRevision,
  }) async {
    events.add('save:${record.prepared == null ? 'committed' : 'prepared'}');
    if (++saves == failSaveAt) throw StateError('disk full');
    return _storage.save(record, expectedRevision: expectedRevision);
  }
}

// 无权限测试插件不应调用业务端口；误调用时直接使测试失败。
class _UnusedPluginPorts implements NyxPluginHostPorts {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected plugin port: ${invocation.memberName}');
}

class _UnusedPluginState implements PluginSessionStateRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected plugin storage: ${invocation.memberName}');
}
