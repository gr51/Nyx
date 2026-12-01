// 定义酒馆兼容原生业务端口、请求上下文及可撤销提交租约。
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';

import 'tavern_protocol.dart';

/// Application-local native RPC authority. None of these fields is decoded
/// from script params; the native document registry supplies the actual lease.
/// This is deliberately not a wire-v1 feature grant or a plugin capability.
abstract interface class TavernNativeRequestContext {
  int get messageIndex;
  String get documentId;
  bool Function() get isCurrent;
  DateTime get deadline;
  Future<void> get revoked;
  CompatibilityScriptLease? get nativeLease;
}

/// Native business port shared by application callers and compatibility
/// translators. Implementations retain session authorization and commit guards.
/// A partial method never implies the complete wire-v1 feature is implemented.
abstract interface class TavernNativeHostBridge {
  Set<String> get supportedNativeMethods;
  Future<Object?> dispatchNative(
    String method,
    Map<String, Object?> params, {
    required TavernNativeRequestContext request,
    required TavernWriteLease lease,
  });
}

final class TavernWriteLease {
  TavernWriteLease({this._parent, this._isCurrent});

  final TavernWriteLease? _parent;
  final bool Function()? _isCurrent;
  bool _active = true;
  bool get isCurrent => _active && (_parent?.isCurrent ?? true) &&
      (_isCurrent?.call() ?? true);

  void check() {
    if (!isCurrent) {
      TavernProtocol.fail(TavernError.unavailable);
    }
  }

  void cancel() {
    _active = false;
  }
}
