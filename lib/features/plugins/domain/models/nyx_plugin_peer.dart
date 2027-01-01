// 定义会话内插件发现、服务描述与可撤销调用上下文。
part of '../services/nyx_plugin_sdk.dart';

typedef NyxPluginServiceHandler = FutureOr<Object?> Function(
  Object? arguments,
  NyxPluginCallContext context,
);

/// 服务只交换有界 JSON；方法不获得调用插件的宿主上下文。
final class NyxPluginService {
  NyxPluginService({
    required this.id,
    this.version = '1.0.0',
    this.description = '',
    required Map<String, NyxPluginServiceHandler> methods,
    this.tool,
  }) : methods = Map.unmodifiable(methods) {
    if (tool != null && !this.methods.containsKey('invoke')) {
      throw ArgumentError('工具服务必须提供 invoke 方法');
    }
    _peerName(id);
    if (version.isEmpty ||
        version.length > 64 ||
        description.length > 1024 ||
        methods.isEmpty ||
        methods.length > 32) {
      throw ArgumentError('插件服务描述无效');
    }
    for (final method in methods.keys) {
      _peerName(method);
    }
  }

  final String id;
  final String version;
  final String description;
  final Map<String, NyxPluginServiceHandler> methods;
  final NyxPluginToolDefinition? tool;
}

final class NyxPluginServiceInfo {
  NyxPluginServiceInfo._(_PeerServiceRegistration registration)
    : id = registration.service.id,
      version = registration.service.version,
      description = registration.service.description,
      tool = registration.service.tool,
      registrationId = registration.id,
      methods = List.unmodifiable(
        registration.service.methods.keys.toList()..sort(),
      );

  final String id;
  final String version;
  final String description;
  final int registrationId;
  final NyxPluginToolDefinition? tool;
  final List<String> methods;
}

/// 只包含当前会话已提交激活的插件；快照不包含宿主句柄或回调。
final class NyxPluginPeer {
  NyxPluginPeer._(_RuntimePlugin entry)
    : id = entry.release.manifest.id,
      name = entry.release.manifest.name,
      version = entry.release.manifest.version,
      digest = entry.release.digest,
      services = List.unmodifiable(
        [
          for (final registration in entry.peerServices.values)
            NyxPluginServiceInfo._(registration),
        ]..sort((a, b) => a.id.compareTo(b.id)),
      );

  final String id;
  final String name;
  final String version;
  final String digest;
  final List<NyxPluginServiceInfo> services;
}

/// 同名服务替换后，旧句柄只能报告撤销失败，不能移除新注册。
final class NyxPluginServiceRegistration {
  NyxPluginServiceRegistration._(this.info, this._dispose);
  final NyxPluginServiceInfo info;
  final bool Function() _dispose;
  bool dispose() => _dispose();
}

/// RPC 错误只公开稳定错误码，不跨插件传递异常文本或栈。
final class NyxPluginRpcException implements Exception {
  const NyxPluginRpcException(this.code);
  final String code;
  @override
  String toString() => 'NyxPluginRpcException($code)';
}

/// 身份由宿主固定；提供方应在异步副作用提交前调用 [checkCurrent]。
/// [revoked] 在取消、超时、任一端撤销、服务替换或调用完成时结束。
final class NyxPluginCallContext {
  NyxPluginCallContext._({
    required this.requestId,
    required this._caller,
    required this._provider,
    required this._registration,
    required this.method,
    required List<String> path,
    required this._timeout,
  }) : _path = List.unmodifiable(path);

  final String requestId;
  final String method;
  final _RuntimePlugin _caller;
  final _RuntimePlugin _provider;
  final _PeerServiceRegistration _registration;
  final List<String> _path;
  final Duration _timeout;
  final _clock = Stopwatch()..start();
  final _ended = Completer<void>();
  final _listeners = <void Function(String)>{};
  String? _reason;

  String get sessionId => _caller.access.sessionId;
  String get callerPluginId => _caller.release.manifest.id;
  String get callerDigest => _caller.release.digest;
  String get providerPluginId => _provider.release.manifest.id;
  String get serviceId => _registration.service.id;
  String get serviceVersion => _registration.service.version;
  int get registrationId => _registration.id;
  Future<void> get revoked => _ended.future;
  bool get isCurrent =>
      _reason == null &&
      _clock.elapsed <= _timeout &&
      _caller.access.isCurrent &&
      _caller.access._active &&
      _provider.access.isCurrent &&
      _provider.access._active &&
      identical(_provider.peerServices[serviceId], _registration);

  void checkCurrent() {
    if (!isCurrent) {
      throw NyxPluginRpcException(
        _reason ??
            (_clock.elapsed > _timeout ? 'rpc_timeout' : 'service_revoked'),
      );
    }
  }

  void _invalidate(String reason) {
    if (_reason != null) return;
    _reason = reason;
    _clock.stop();
    _ended.complete();
    for (final listener in _listeners.toList()) {
      listener(reason);
    }
    _listeners.clear();
  }
}
