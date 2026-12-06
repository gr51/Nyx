// 仅在打开原生角色卡会话时挂载其 ESM 面板，并复用会话原生 SDK 能力与撤销链。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_session_routes.dart';

import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_plugin_script_lease.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

class NativeCardScriptPanel extends StatefulWidget {
  const NativeCardScriptPanel({
    super.key,
    required this.host,
    required this.model,
    required this.characterId,
    required this.name,
    required this.blueprint,
    required this.repository,
  });

  final ChatNativePluginHost host;
  final ChatViewModel model;
  final String characterId;
  final String name;
  final Future<NyxCardNativeBlueprint?> blueprint;
  final CharacterNativeScriptRepository repository;

  @override
  State<NativeCardScriptPanel> createState() => _NativeCardScriptPanelState();
}

class _NativeCardScriptPanelState extends State<NativeCardScriptPanel> {
  LocalPluginRuntime? _runtime;
  ModalRoute<dynamic>? _route;
  PluginSessionRoutes? _sessionRoutes;
  bool _routeCurrent = true;
  int _generation = 0;
  bool _failed = false;

  bool _current(int generation) =>
      mounted &&
      _generation == generation &&
      widget.host.isCurrent &&
      (_sessionRoutes?.isCurrent(_route) ?? (_route?.isCurrent ?? true)) &&
      widget.model.currentSession?.character.id == widget.characterId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final routesChanged = _bindRoutes();
    final routeChanged = !identical(_route, route);
    if (routeChanged) {
      _route?.animation?.removeStatusListener(_routeChanged);
      _route = route;
      route?.animation?.addStatusListener(_routeChanged);
    }
    final current = _sessionRoutes!.isCurrent(route);
    if (routeChanged ||
        routesChanged ||
        _routeCurrent != current ||
        _generation == 0) {
      _routeCurrent = current;
      _restart();
    }
  }

  bool _bindRoutes() {
    final routes = PluginSessionRoutes.forRegistry(widget.host.registry);
    if (identical(routes, _sessionRoutes)) return false;
    _sessionRoutes?.removeListener(_routeStateChanged);
    _sessionRoutes = routes..addListener(_routeStateChanged);
    return true;
  }

  @override
  void didUpdateWidget(NativeCardScriptPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.host, widget.host) ||
        !identical(oldWidget.model, widget.model) ||
        oldWidget.characterId != widget.characterId ||
        !identical(oldWidget.blueprint, widget.blueprint) ||
        !identical(oldWidget.repository, widget.repository)) {
      _bindRoutes();
      _routeCurrent = _sessionRoutes!.isCurrent(_route);
      _restart();
    }
  }

  void _routeChanged(AnimationStatus _) => _routeStateChanged();

  void _routeStateChanged() {
    if (!mounted) return;
    final current = _sessionRoutes!.isCurrent(_route);
    if (_routeCurrent == current) return;
    _routeCurrent = current;
    setState(_restart);
  }

  void _restart() {
    _generation++;
    _runtime?.dispose();
    _runtime = null;
    _failed = false;
    final generation = _generation;
    if (_current(generation)) unawaited(_load(generation));
  }

  Future<void> _load(int generation) async {
    try {
      final blueprint = await widget.blueprint;
      if (!_current(generation)) return;
      final script = blueprint?.script;
      if (script == null) return;
      final files = await widget.repository.loadNativeScriptFiles(
        widget.characterId,
      );
      if (!_current(generation)) return;
      // 摘要同时绑定入口/贡献清单与执行域的完整字节，既不暴露路径也不复用旧内容授权。
      final paths = files.keys.toList()..sort();
      final digest = sha256
          .convert(
            utf8.encode(
              jsonEncode({
                'script': script.toJson(),
                'files': {
                  for (final path in paths) path: base64Encode(files[path]!),
                },
              }),
            ),
          )
          .toString();
      final release = NyxPluginRelease(
        manifest: PluginManifestV2(
          id: 'nyx-card-script-${sha256.convert(utf8.encode(widget.characterId)).toString().substring(0, 24)}',
          name: widget.name,
          version: '1.0.0',
          minAppVersion: '0.0.0',
          contributions: script.contributions == null
              ? null
              : PluginContributionManifest.fromJson(script.contributions!),
        ),
        digest: digest,
      );
      late final LocalPluginRuntime runtime;
      final lease = ChatPluginScriptLease(
        host: widget.host,
        release: release,
        isCurrent: () => _current(generation),
        readAsset: (path) async {
          if (!_current(generation) || !files.containsKey(path)) {
            throw StateError('原生卡脚本资源不可用');
          }
          return files[path]!;
        },
        publishEvent: (event) => runtime.publishSdk(event),
      );
      runtime = LocalPluginRuntime(
        configuration: PluginRuntimeConfiguration(
          sessionId: widget.host.sessionId,
          instanceId: '${release.manifest.id}:$generation',
          epoch: widget.model.captureSettings()!.epoch,
          entry: script.entry,
          css: script.css,
          files: {
            for (final item in files.entries)
              item.key: Uint8List.fromList(item.value),
          },
          capabilities: const {'ui.render', 'sdk.invoke'},
        ),
        isCurrent: () => _current(generation),
        onStorage: (_) async => throw StateError('原生脚本请通过 SDK 访问存储'),
        onSdk: lease.invoke,
        onDocumentRevoked: lease.revoke,
      );
      if (!_current(generation)) {
        runtime.dispose();
        return;
      }
      setState(() => _runtime = runtime);
    } catch (_) {
      if (_current(generation)) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _generation++;
    _route?.animation?.removeStatusListener(_routeChanged);
    _sessionRoutes?.removeListener(_routeStateChanged);
    _runtime?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    if (runtime != null) {
      return PluginRuntimePanel(runtime: runtime, height: 96);
    }
    if (!_failed) return const SizedBox.shrink();
    return TextButton(
      onPressed: () => setState(_restart),
      child: const Text('原生卡脚本未能载入，重试'),
    );
  }
}
