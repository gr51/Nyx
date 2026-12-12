// 将一个脚本文档的 JSON SDK 调用绑定到当前会话宿主，并同步撤销旧文档租约。
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/plugins/bridge/nyx_plugin_script_bridge.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'package:nyx/features/plugins/host/chat_native_plugin_host.dart';

/// 安装插件和原生卡脚本只共享能力接线，不感知任何特定插件业务。
final class ChatPluginScriptLease {
  ChatPluginScriptLease({
    required this.host,
    required this.release,
    required this.isCurrent,
    required this.readAsset,
    required this.publishEvent,
    this.explicitPermissions,
  }) {
    prepare();
  }

  final ChatNativePluginHost host;
  final NyxPluginRelease release;
  final bool Function() isCurrent;
  final Future<List<int>> Function(String path) readAsset;
  final Future<bool> Function(Map<String, Object?> event) publishEvent;
  final Set<String>? explicitPermissions;
  Object _owner = Object();
  NyxPluginScriptBridge? _bridge;
  NyxPluginHostContext? _context;
  Future<NyxPluginScriptBridge>? _attaching;

  /// 恢复后的文档在执行前重新登记依赖，即使入口不调用 SDK。
  void prepare() {
    final owner = _owner;
    host.registerScript(
      ChatNativePluginScriptBinding(
        release: release,
        isDocumentCurrent: () =>
            identical(owner, _owner) && isCurrent() && host.isCurrent,
        readAsset: readAsset,
        owner: owner,
        explicitPermissions: explicitPermissions,
      ),
    );
  }

  Future<Object?> invoke(PluginSdkRequest request) async {
    final owner = _owner;
    bool current() =>
        identical(owner, _owner) &&
        isCurrent() &&
        host.isCurrent &&
        request.isDocumentCurrent();
    if (!current()) throw StateError('脚本文档已撤销');
    prepare();
    if (_context?.isCurrent == false) {
      if (kDebugMode) debugPrint('NyxImportTrace lease re-attach plugin=${release.manifest.id}');
      _bridge?.dispose();
      _bridge = null;
      _context = null;
    }
    var bridge = _bridge;
    if (bridge == null) {
      final attaching = _attaching ??= _attach(current, owner);
      try {
        bridge = await attaching;
      } finally {
        // 失败和成功都释放 Future；旧挂载完成也不能清除新文档的挂载。
        if (identical(_attaching, attaching)) _attaching = null;
      }
    }
    if (!current()) throw StateError('脚本文档已撤销');
    return bridge.invoke(request.operation, request.arguments);
  }

  Future<NyxPluginScriptBridge> _attach(
    bool Function() current,
    Object owner,
  ) async {
    final context = await host.attachScript(
      release: release,
      isDocumentCurrent: current,
      readAsset: readAsset,
      owner: owner,
      explicitPermissions: explicitPermissions,
    );
    if (kDebugMode) debugPrint('NyxImportTrace lease attach plugin=${release.manifest.id}');
    if (!current()) {
      host.detachScript(release.manifest.id, owner: owner);
      throw StateError('脚本文档已撤销');
    }
    final bridge = NyxPluginScriptBridge(
      host: context,
      isCurrent: current,
      publishEvent: publishEvent,
    );
    _context = context;
    _bridge = bridge;
    unawaited(
      context.revoked.then((_) {
        bridge.dispose();
        if (identical(_bridge, bridge)) {
          _bridge = null;
          _context = null;
        }
      }),
    );
    return bridge;
  }

  /// 在 reload/detach/销毁时同步调用，异步挂载无法重新激活已失效的文档。
  void revoke() {
    final owner = _owner;
    _owner = Object();
    _bridge?.dispose();
    _bridge = null;
    _context = null;
    _attaching = null;
    host.detachScript(release.manifest.id, owner: owner);
  }
}
