// 单个会话的小手机运行状态：串行读写私有状态、合并卡片配置、广播变更并提供绑定变量读取。
import 'dart:async';

import '../models/phone_action.dart';
import '../models/phone_config.dart';
import '../models/phone_state.dart';
import '../repositories/phone_state_repository.dart';
import 'phone_state_reducer.dart';

/// 读取卡片配置与绑定变量所需的会话变量快照。
typedef PhoneVariableReader = Future<Map<String, Object?>> Function();

final class PhoneSession {
  PhoneSession({
    required this._repository,
    required this._readVariables,
    PhoneStateReducer? reducer,
  }) : reducer = reducer ?? PhoneStateReducer();

  final PhoneStateRepository _repository;
  final PhoneVariableReader _readVariables;
  final PhoneStateReducer reducer;
  final _changes = StreamController<PhoneState>.broadcast();
  Future<void> _tail = Future.value();
  bool _disposed = false;
  bool _loaded = false;

  PhoneState _state = PhoneState.empty;
  PhoneConfig _config = PhoneConfig.fallback;
  bool _settingsInject = true;
  int _contextMessages = 6;

  /// 用户正在查看的联系人会话；该会话的新消息不计未读。
  String? openContactId;

  /// 最近一次写入失败的原因；界面据此提示重试。
  String? lastError;

  PhoneState get state => _state;
  PhoneConfig get config => _config;
  Stream<PhoneState> get changes => _changes.stream;
  bool get autoInject => _config.autoInject && _settingsInject;
  int get contextMessages => _contextMessages;
  bool get disposed => _disposed;

  void updateSettings({required bool autoInject, required int contextMessages}) {
    _settingsInject = autoInject;
    _contextMessages = contextMessages.clamp(0, 20);
  }

  /// 读取私有状态并补入配置中的联系人；配置变化后可重复调用。
  /// 读取失败时以空状态继续展示，但不写盘，避免覆盖未能读出的已有记录。
  Future<void> load(PhoneConfig config) => _serial(() async {
    _config = config;
    PhoneState loaded;
    try {
      loaded = await _repository.load();
      _loaded = true;
    } on Object {
      if (_loaded) {
        loaded = _state;
      } else {
        loaded = PhoneState.empty;
        lastError = '小手机记录未能读取';
      }
    }
    await _commit(reducer.seed(loaded, config), persist: false);
  });

  Map<String, Object?> _variables = const {};

  /// 最近一次读取的会话变量，供联系人绑定值展示。
  Map<String, Object?> get variables => _variables;

  /// 重新读取会话变量并通知界面；读取失败时保留上一次的值。
  Future<void> refreshVariables() async {
    try {
      final next = await _readVariables();
      if (_disposed) return;
      _variables = next;
      _changes.add(_state);
    } on Object {
      return;
    }
  }

  /// 应用回复动作；[fingerprint] 已处理过时跳过，避免重复完成事件重复写入。
  Future<bool> applyReply(String fingerprint, List<PhoneAction> actions) =>
      _serial(() async {
        if (actions.isEmpty || _state.seenReplies.contains(fingerprint)) {
          return false;
        }
        final next = reducer.remember(
          reducer.apply(_state, actions, openContactId: openContactId),
          fingerprint,
        );
        await _commit(next);
        return true;
      });

  Future<void> update(PhoneState Function(PhoneState state) change) =>
      _serial(() async {
        final next = change(_state);
        if (!identical(next, _state)) await _commit(next);
      });

  /// 本轮请求已带上手机内容后调用。
  Future<void> markSynced() => _serial(() async {
    if (reducer.hasUnsynced(_state)) await _commit(reducer.markSynced(_state));
  });

  void dispose() {
    _disposed = true;
    unawaited(_changes.close());
  }

  Future<T> _serial<T>(Future<T> Function() work) {
    final next = _tail.then((_) {
      if (_disposed) throw StateError('小手机会话已结束');
      return work();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// 先更新内存再写盘；写盘失败保留内存状态并记录原因，下一次成功写入会补齐。
  Future<void> _commit(PhoneState next, {bool persist = true}) async {
    _state = next;
    if (persist && !_loaded) {
      lastError ??= '小手机记录未能读取';
    } else if (persist) {
      try {
        await _repository.save(next);
        lastError = null;
      } on Object {
        if (_disposed) return;
        lastError = '小手机记录未能保存';
      }
    }
    if (!_disposed) _changes.add(next);
  }
}

/// 按点分隔路径读取嵌套变量值，例如 `stats.affinity`。
Object? readVariablePath(Map<String, Object?> scope, String path) {
  if (scope.containsKey(path)) return scope[path];
  Object? current = scope;
  for (final part in path.split('.')) {
    if (current is Map && current.containsKey(part)) {
      current = current[part];
    } else if (current is List) {
      final index = int.tryParse(part);
      if (index == null || index < 0 || index >= current.length) return null;
      current = current[index];
    } else {
      return null;
    }
  }
  return current;
}
