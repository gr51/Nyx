// 以现有会话 RPC 服务目录承载函数工具，统一发现、修订身份、参数校验和执行确认。
part of 'nyx_plugin_sdk.dart';

final class NyxPluginToolDefinition {
  NyxPluginToolDefinition({
    required this.name,
    required Map<String, Object?> parameters,
    this.displayName = '',
    this.description = '',
    this.readOnly = false,
  }) : schema = NyxToolSchema(parameters) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$').hasMatch(name) ||
        displayName.length > 120 ||
        description.length > 1024) {
      throw ArgumentError('工具名称或描述无效');
    }
  }
  final String name;
  final String displayName;
  final String description;
  final bool readOnly;
  final NyxToolSchema schema;
  Map<String, Object?> get parameters => schema.value;
}

/// 发现快照固定注册身份；同名替换不会让旧执行循环切换到新回调。
final class NyxPluginToolInfo {
  NyxPluginToolInfo._(this.pluginId, NyxPluginServiceInfo service)
    : serviceId = service.id,
      registrationId = service.registrationId,
      definition = service.tool!,
      modelName =
          't_${sha256.convert(utf8.encode('$pluginId/${service.id}')).toString().substring(0, 24)}_${service.tool!.name}';
  final String pluginId;
  final String serviceId;
  final int registrationId;
  final String modelName;
  final NyxPluginToolDefinition definition;

  Map<String, Object?> get _modelTool => {
    'type': 'function',
    'function': {
      'name': modelName,
      'description': definition.description,
      'parameters': definition.schema.value,
    },
  };
}

/// 这里只包装 peer service，不保存第二份注册表或执行器生命周期。
final class NyxPluginTools {
  NyxPluginTools._(this._host);
  final NyxPluginHostContext _host;

  NyxPluginServiceRegistration register(
    NyxPluginToolDefinition definition,
    NyxPluginServiceHandler action,
  ) => _host.plugins.registerService(
    NyxPluginService(
      id: 'tool.${definition.name}',
      description: definition.description,
      tool: definition,
      methods: {
        'invoke': (arguments, context) async {
          context.checkCurrent();
          definition.schema.validate(arguments);
          if (jsonEncode(arguments).length > 16384) {
            throw ArgumentError('工具参数超过范围');
          }
          final cancellation = NyxPluginCancellationToken();
          void revoked(String _) => cancellation.cancel();
          context._listeners.add(revoked);
          try {
            if (!definition.readOnly) {
              final answer = await _host.ui.popup(
                PluginPopupRequest(
                  kind: PluginPopupKind.confirm,
                  title: definition.displayName.isEmpty
                      ? definition.name
                      : definition.displayName,
                  message:
                      '调用方：${context.callerPluginId}\n${definition.description}\n\n${jsonEncode(arguments)}',
                  confirmLabel: '执行',
                ),
                cancellationToken: cancellation,
              );
              context.checkCurrent();
              if (answer.code != 1) {
                throw const NyxPluginRpcException('tool_denied');
              }
            }
            context.checkCurrent();
            final result = await action(arguments, context);
            context.checkCurrent();
            return result;
          } finally {
            context._listeners.remove(revoked);
            cancellation.cancel();
          }
        },
      },
    ),
  );

  bool unregister(String name, {int? registrationId}) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,31}$').hasMatch(name)) {
      throw ArgumentError('工具名称无效');
    }
    return _host.plugins.unregisterService(
      'tool.$name',
      registrationId: registrationId,
    );
  }

  List<NyxPluginToolInfo> list({bool includePeers = false}) =>
      List.unmodifiable([
        for (final peer in _host.plugins.list())
          if (includePeers || peer.id == _host.pluginId)
            for (final service in peer.services)
              if (service.tool != null) NyxPluginToolInfo._(peer.id, service),
      ]);

  NyxPluginToolInfo resolve(
    String pluginId,
    String serviceId,
    int registrationId,
  ) {
    final peer = _host.plugins.get(pluginId);
    final service = peer?.services.where((s) => s.id == serviceId).firstOrNull;
    if (service == null ||
        service.tool == null ||
        service.registrationId != registrationId) {
      throw const NyxPluginRpcException('service_revoked');
    }
    return NyxPluginToolInfo._(pluginId, service);
  }

  Future<Object?> invoke(
    NyxPluginToolInfo tool,
    Map<String, Object?> arguments, {
    Duration timeout = const Duration(seconds: 30),
    NyxPluginCancellationToken? cancellationToken,
    String? parentRequestId,
  }) {
    _host._requireActive();
    resolve(tool.pluginId, tool.serviceId, tool.registrationId);
    tool.definition.schema.validate(arguments);
    return _host.plugins.call(
      tool.pluginId,
      tool.serviceId,
      'invoke',
      registrationId: tool.registrationId,
      arguments: arguments,
      timeout: timeout,
      cancellation: cancellationToken,
      parentRequestId: parentRequestId,
    );
  }
}
