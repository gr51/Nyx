// 将已校验 NyxCard 蓝图接入会话原生 HUD，复用真实授权及变量存储，不执行脚本。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../library/domain/models/nyx_card_native_blueprint.dart';
import '../../../plugins/domain/models/plugin_abi_v2.dart';
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import 'chat_native_plugin_host.dart';

/// 蓝图由严格信封解码后的数据层提供，release 由当前会话授权所有者提供。
final class NyxCardNativePluginAdapter {
  const NyxCardNativePluginAdapter({required this.blueprint});

  final NyxCardNativeBlueprint blueprint;
  static const pluginId = 'nyx-card-native-hud';
  static const requiredPermissions = {
    'variables.read',
    'events.subscribe',
    'ui.render',
  };

  ChatNativePluginRegistration registration({
    required NyxPluginRelease release,
    Map<String, Object?> Function()? readProjectedState,
    Listenable? changes,
    bool Function()? isCurrent,
  }) {
    if ((readProjectedState != null || changes != null || isCurrent != null) &&
        (readProjectedState == null || changes == null || isCurrent == null)) {
      throw ArgumentError('原生状态投影需要同一会话的读取、变更与租约端口');
    }
    final slots = release.manifest.contributions.slots;
    if (release.manifest.id != pluginId ||
        slots.length != 1 ||
        !slots.contains(PluginSlotId.chatStatusHud) ||
        !requiredPermissions.containsAll(release.grantedPermissions) ||
        !release.grantedPermissions.containsAll(const {
          'variables.read',
          'ui.render',
        }) ||
        release.networkOrigins.isNotEmpty) {
      throw const FormatException('原生状态视图缺少会话授权');
    }
    return ChatNativePluginRegistration(
      release: release,
      start: (activeRelease, host) async {
        if (!identical(activeRelease, release) ||
            !identical(host.release, release)) {
          throw const FormatException('原生状态视图授权已变更');
        }
        if (blueprint.statusHud.isEmpty) return;
        final runtime = _NativeHudRuntime(
          blueprint,
          host,
          readProjectedState: readProjectedState,
          changes: changes,
          isCurrent: isCurrent,
        );
        await runtime.start();
      },
    );
  }
}

/// 每个租约持有一个刷新器；合并事件，只允许最新会话的读取结果发布。
final class _NativeHudRuntime {
  _NativeHudRuntime(
    this.blueprint,
    this.host, {
    this.readProjectedState,
    this.changes,
    this.isCurrent,
  });

  final NyxCardNativeBlueprint blueprint;
  final NyxPluginHostContext host;
  final Map<String, Object?> Function()? readProjectedState;
  final Listenable? changes;
  final bool Function()? isCurrent;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Map<String, String> _shown = {};
  bool _dirty = false;
  Future<void>? _refreshing;

  bool get _allowed => host.isCurrent && (isCurrent?.call() ?? true);

  Future<void> start() async {
    unawaited(host.revoked.then((_) {
      changes?.removeListener(_onChange);
      for (final subscription in _subscriptions) {
        unawaited(subscription.cancel());
      }
      _subscriptions.clear();
    }));
    if (!host.isCurrent) return;
    changes?.addListener(_onChange);
    if (changes == null &&
        host.release.grantedPermissions.contains('events.subscribe')) {
      for (final topic in const ['chat.reply.completed', 'chat.swipe.changed']) {
        if (!host.isCurrent) return;
        _subscriptions.add(host.events.subscribe(topic).listen((_) => _onChange()));
      }
    }
    if (host.isCurrent) await _refreshAfterEvent();
  }

  void _onChange() => unawaited(_refreshAfterEvent());

  Future<void> _refreshAfterEvent() async {
    try {
      await refresh();
    } catch (_) {
      _publishFailure();
    }
  }

  Future<void> refresh() {
    if (!host.isCurrent) return Future.value();
    _dirty = true;
    return _refreshing ??= Future<void>.microtask(() async {
      try {
        await _drain();
      } finally {
        _refreshing = null;
        if (_dirty && host.isCurrent) _onChange();
      }
    });
  }

  Future<void> _drain() async {
    while (_dirty && host.isCurrent) {
      _dirty = false;
      if (!_allowed) {
        _clear();
        return;
      }
      final variables = readProjectedState?.call() ??
          await host.variables.readScope(NyxVariableScope.chat);
      if (!_allowed) {
        _clear();
        return;
      }
      if (_dirty) continue;
      final presentation = blueprint.presentationFrom(variables);
      final shown = <String, String>{};
      for (var i = 0; i < blueprint.statusHud.length; i++) {
        if (!_allowed) {
          _clear();
          return;
        }
        final item = blueprint.statusHud[i];
        final metadata = presentation[item.key];
        if (metadata == null) {
          if (_shown.containsKey(item.key)) host.ui.unregister('hud.${item.key}');
          continue;
        }
        // 比较最终显示快照，条件依赖、文本和分组子项变化也必须发布。
        final signature = jsonEncode(metadata);
        shown[item.key] = signature;
        if (_shown[item.key] == signature) continue;
        host.ui.register(PluginSlotContribution(
          contributionId: 'hud.${item.key}',
          pluginId: host.pluginId,
          slot: PluginSlotId.chatStatusHud,
          label: item.label,
          iconName: 'info',
          priority: -i,
          metadata: metadata,
        ));
      }
      _shown = shown;
      host.ui.unregister('hud:retry');
    }
  }

  void _clear() {
    _shown = {};
    if (!host.isCurrent) return;
    for (final item in blueprint.statusHud) {
      host.ui.unregister('hud.${item.key}');
    }
    host.ui.unregister('hud:retry');
  }

  void _publishFailure() {
    if (!_allowed) return;
    _shown = {};
    for (final item in blueprint.statusHud) {
      if (!_allowed) return;
      host.ui.unregister('hud.${item.key}');
    }
    if (!_allowed) return;
    host.ui.register(PluginSlotContribution(
      contributionId: 'hud:retry',
      pluginId: host.pluginId,
      slot: PluginSlotId.chatStatusHud,
      label: '状态读取失败，重试',
      iconName: 'info',
      onAction: (_) => _refreshAfterEvent(),
    ));
  }
}
