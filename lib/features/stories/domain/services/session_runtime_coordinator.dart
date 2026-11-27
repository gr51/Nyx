// 协调会话模式推荐、切换检查点、原生插件和酒馆运行态恢复。
import 'package:nyx/features/plugins/domain/services/plugin_lifecycle_manager.dart';
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';

import '../models/chat_runtime_mode.dart';
import '../repositories/session_runtime_repository.dart';
import 'runtime_mode_switcher.dart';

typedef RebuildSessionRuntime =
    Future<void> Function(
      RuntimeSwitchState state,
      StCompatRuntimeSnapshot? compatibility,
    );

final class SessionRuntimeCoordinator {
  SessionRuntimeCoordinator({
    required this.sessionId,
    required SessionRuntimeRepository repository,
    this.pluginLifecycle,
    this.nativePluginIds,
    this.now,
    bool? hasCardScripts,
    Iterable<String> enabledStExtensionIds = const [],
  }) : _repository = repository,
       _hasCardScripts = hasCardScripts,
       _state = RuntimeSwitchState(
         sessionId: sessionId,
         activeMode: ChatRuntimeMode.native,
         sessionRevision: 0,
         enabledStExtensionIds: enabledStExtensionIds.toList(),
         pausedStExtensionIds: enabledStExtensionIds.toList(),
       ) {
    if (pluginLifecycle != null &&
        pluginLifecycle!.snapshot.sessionId != sessionId) {
      throw ArgumentError('插件运行态不属于当前会话');
    }
  }

  final String sessionId;
  final SessionRuntimeRepository _repository;
  final PluginLifecycleManager? pluginLifecycle;
  final Iterable<String> Function()? nativePluginIds;
  final DateTime Function()? now;
  RuntimeSwitchState _state;
  StCompatRuntimeSnapshot? _compatibility;
  bool? _hasCardScripts;
  RuntimeSwitchState? _prepared;
  StCompatRuntimeSnapshot? _preparedCompatibility;
  int? _revision;
  bool _restored = false;
  bool _switching = false;
  Future<void> _tail = Future<void>.value();

  RuntimeSwitchState get state => _state;
  StCompatRuntimeSnapshot? get compatibilitySnapshot => _compatibility;

  RuntimeModeRecommendation recommend({bool? hasCardScripts}) =>
      RuntimeModeRecommender.inspect(
        activeStExtensions: [
          ...state.enabledStExtensionIds,
          ...state.activeStExtensionIds,
          ...state.pausedStExtensionIds,
        ],
        hasCardScripts:
            hasCardScripts == true || _hasCardScripts == true,
      );

  /// 读取已完成的切换。宿主可据此恢复已确认的模式和兼容页面。
  Future<void> restore() => _enqueue(() async {
    if (_restored) return;
    final stored = await _repository.load(sessionId);
    final record = stored?.record;
    final restored = record?.committed ?? _state;
    if (restored.sessionId != sessionId ||
        (record?.compatibility != null &&
            record!.compatibility!.sessionId != sessionId)) {
      throw const FormatException('运行态快照不属于当前会话');
    }
    await pluginLifecycle?.switchMode(restored.activeMode);
    _hasCardScripts =
        _hasCardScripts == true || record?.hasCardScripts == true;
    _compatibility = record?.compatibility;
    _revision = stored?.revision;
    _state = restored;
    _restored = true;
  });

  /// 先完成旧运行态的快照写入，再保存检查点并销毁旧运行态。
  Future<RuntimeSwitchResult> switchTo(
    ChatRuntimeMode target, {
    required bool confirmed,
    required bool Function() isIdle,
    required Future<void> Function() freeze,
    required Future<void> Function(RuntimeSwitchState state) destroy,
    required RebuildSessionRuntime rebuild,
  }) async {
    if (!confirmed) return _rejected('请先确认会话运行模式');
    if (_switching) return _rejected('运行模式切换正在进行中');
    if (!_restored) return _rejected('请先恢复会话运行态');
    _switching = true;
    try {
      await _tail;
      final previous = _state.copyWith(
        preservedNativePluginIds: [
          ...?nativePluginIds?.call(),
          ...?pluginLifecycle?.snapshot.installations.keys,
          if (nativePluginIds == null && pluginLifecycle == null)
            ..._state.preservedNativePluginIds,
        ],
      );
      RuntimeSwitchState? startingTarget;
      final adapter = InMemoryRuntimeSwitchAdapter(
        onFreeze: (_) async {
          // 冻结期间宿主仍需通过写队列刷新旧模式的快照。
          await freeze();
          if (!isIdle()) throw StateError('当前会话不再空闲');
        },
        onCommit: (_, next) => _enqueue(() async {
          if (!isIdle()) throw StateError('当前会话不再空闲');
          await _save(previous, prepared: next);
          _prepared = next;
        }),
        onDestroy: (_, source) => destroy(source),
        onRebuild: (mode, next) async {
          await pluginLifecycle?.switchMode(mode);
          startingTarget = next;
          await rebuild(next, _compatibility);
          await _enqueue(() async {
            final snapshot = _preparedCompatibility ?? _compatibility;
            await _save(next, compatibility: snapshot);
            _compatibility = snapshot;
            _state = next;
            _clearPrepared();
          });
        },
        onRollback: (_, source) async {
          // 磁盘上的准备检查点不会参与冷恢复；旧模式仍是已提交状态。
          try {
            final started = startingTarget;
            if (started != null) await destroy(started);
          } finally {
            await _enqueue(() async => _clearPrepared());
            try {
              await pluginLifecycle?.switchMode(source.activeMode);
            } finally {
              await rebuild(source, _compatibility);
            }
          }
        },
      );
      final switcher = RuntimeModeSwitcher(
        initialState: previous,
        adapter: adapter,
        now: now,
      );
      return await switcher.switchTo(target, isGenerating: !isIdle());
    } finally {
      _switching = false;
    }
  }

  /// 按挂载时的模式修订隔离页面退出后的回调，且只接受更新的路由快照。
  Future<void> saveCompatibilitySnapshot(
    StCompatRuntimeSnapshot snapshot, {
    required int modeRevision,
  }) => _enqueue(() async {
    if (snapshot.sessionId != sessionId) {
      throw const FormatException('酒馆快照不属于当前会话');
    }
    final prepared = _prepared;
    if (prepared != null) {
      if (prepared.activeMode == ChatRuntimeMode.compatibility &&
          prepared.sessionRevision == modeRevision &&
          snapshot.revision >
              ((_preparedCompatibility ?? _compatibility)?.revision ?? -1)) {
        _preparedCompatibility = snapshot;
      }
      return;
    }
    if (!_restored ||
        _state.activeMode != ChatRuntimeMode.compatibility ||
        _state.sessionRevision != modeRevision ||
        snapshot.revision <= (_compatibility?.revision ?? -1)) {
      return;
    }
    await _save(_state, compatibility: snapshot);
    _compatibility = snapshot;
  });

  Future<void> setStExtensionEnabled(
    String id,
    bool enabled, {
    int? modeRevision,
  }) {
    if (_switching) {
      return Future<void>.error(StateError('运行模式切换正在进行中'));
    }
    return _enqueue(() async {
        if (!_restored ||
            _state.activeMode != ChatRuntimeMode.compatibility ||
            (modeRevision != null && _state.sessionRevision != modeRevision)) {
          throw StateError('当前会话未启用酒馆兼容模式');
        }
        if (id.isEmpty || id.trim() != id) {
          throw const FormatException('酒馆扩展标识无效');
        }
        final ids = _state.enabledStExtensionIds.toSet();
        if (!(enabled ? ids.add(id) : ids.remove(id))) return;
        final next = _state.copyWith(
          enabledStExtensionIds: ids.toList(),
          activeStExtensionIds: ids.toList(),
        );
        await _save(next);
        _state = next;
      });
  }

  void _clearPrepared() {
    _prepared = null;
    _preparedCompatibility = null;
  }

  RuntimeSwitchResult _rejected(String reason) => RuntimeSwitchResult(
    succeeded: false,
    activeMode: state.activeMode,
    checkpoint: state.lastCheckpoint,
    failureReason: reason,
  );

  Future<void> _save(
    RuntimeSwitchState committed, {
    RuntimeSwitchState? prepared,
    StCompatRuntimeSnapshot? compatibility,
  }) async {
    _revision = await _repository.save(
      SessionRuntimeRecord(
        committed: committed,
        prepared: prepared,
        compatibility: compatibility ?? _compatibility,
        hasCardScripts: _hasCardScripts ?? false,
      ),
      expectedRevision: _revision,
    );
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final task = _tail.then((_) => action());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }
}
