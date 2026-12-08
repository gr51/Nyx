// 仅在打开原生角色卡会话并获逐会话授权后启动其 ESM 生命周期，支持无头模式与可折叠 UI 槽位。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/models/nyx_card_script_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_session_routes.dart';

import 'package:nyx/features/plugins/host/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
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

final class _PreparedCardScript {
  const _PreparedCardScript({
    required this.script,
    required this.files,
    required this.release,
    required this.grant,
  });

  final NyxCardScriptBlueprint script;
  final Map<String, List<int>> files;
  final NyxPluginRelease release;
  final ChatPluginGrant grant;
}

class _NativeCardScriptPanelState extends State<NativeCardScriptPanel> {
  LocalPluginRuntime? _runtime;
  _PreparedCardScript? _prepared;
  ModalRoute<dynamic>? _route;
  PluginSessionRoutes? _sessionRoutes;
  bool _routeCurrent = true;
  int _generation = 0;
  bool _failed = false;
  bool _authorizing = false;
  bool _expanded = true;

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
    _prepared = null;
    _failed = false;
    _authorizing = false;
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
      final pluginId =
          'nyx-card-script-${sha256.convert(utf8.encode(widget.characterId)).toString().substring(0, 24)}';
      final release = NyxPluginRelease(
        manifest: PluginManifestV2(
          id: pluginId,
          name: widget.name,
          version: '1.0.0',
          minAppVersion: '0.0.0',
          contributions: script.contributions == null
              ? null
              : PluginContributionManifest.fromJson(script.contributions!),
        ),
        digest: digest,
      );
      final grantCapabilities = <String>{
        ...script.permissions,
        if (script.ui.mode == NyxCardScriptUiMode.panel) 'ui.render',
      };
      final grant = ChatPluginGrant(
        id: pluginId,
        digest: digest,
        capabilities: grantCapabilities,
      );
      final prepared = _PreparedCardScript(
        script: script,
        files: files,
        release: release,
        grant: grant,
      );
      final token = widget.model.captureSettings();
      if (token == null || !_current(generation)) return;
      final authorized = widget.model.isPluginGrantActive(token, grant);
      _expanded = script.ui.initiallyExpanded;
      if (!authorized) {
        setState(() => _prepared = prepared);
        return;
      }
      _startRuntime(generation, prepared, epoch: token.epoch);
    } catch (_) {
      if (_current(generation)) setState(() => _failed = true);
    }
  }

  void _startRuntime(
    int generation,
    _PreparedCardScript prepared, {
    required int epoch,
  }) {
    final script = prepared.script;
    final files = prepared.files;
    final release = prepared.release;
    final isPanel = script.ui.mode == NyxCardScriptUiMode.panel;
    late final LocalPluginRuntime runtime;
    final lease = ChatPluginScriptLease(
      host: widget.host,
      release: release,
      explicitPermissions: script.permissions.isEmpty
          ? null
          : prepared.grant.capabilities,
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
        epoch: epoch,
        entry: script.entry,
        css: script.css,
        files: {
          for (final item in files.entries)
            item.key: Uint8List.fromList(item.value),
        },
        capabilities: isPanel
            ? const {'ui.render', 'sdk.invoke'}
            : const {'sdk.invoke'},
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
    setState(() {
      _prepared = prepared;
      _runtime = runtime;
    });
  }

  Future<void> _authorizeAndStart() async {
    final prepared = _prepared;
    final generation = _generation;
    if (prepared == null || _authorizing || !_current(generation)) return;
    final session = widget.model.currentSession;
    final token = widget.model.captureSettings();
    if (session == null || token == null) return;
    setState(() => _authorizing = true);
    try {
      final saved = await widget.model.setPluginGrants(token, [
        ...session.pluginGrants.where((item) => item.id != prepared.grant.id),
        prepared.grant,
      ]);
      if (!_current(generation)) return;
      if (saved && widget.model.isPluginGrantActive(token, prepared.grant)) {
        _authorizing = false;
        _startRuntime(generation, prepared, epoch: token.epoch);
      } else {
        setState(() => _authorizing = false);
      }
    } catch (_) {
      if (_current(generation)) setState(() => _authorizing = false);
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
    final prepared = _prepared;
    if (runtime != null && prepared != null) {
      final ui = prepared.script.ui;
      if (ui.mode == NyxCardScriptUiMode.headless) {
        return ValueListenableBuilder<PluginRuntimeState>(
          valueListenable: runtime.state,
          builder: (context, state, _) {
            if (state != PluginRuntimeState.failed) {
              return const SizedBox.shrink();
            }
            return TextButton(
              onPressed: () => setState(_restart),
              child: const Text('原生卡后台脚本未能运行，重试'),
            );
          },
        );
      }
      final panel = PluginRuntimePanel(runtime: runtime, height: ui.height);
      if (!ui.collapsible) return panel;
      final theme = Theme.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.extension_outlined,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${widget.name} · 卡片脚本',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_more_rounded
                        : Icons.expand_less_rounded,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) panel,
        ],
      );
    }
    if (prepared != null && runtime == null && !_failed) {
      final theme = Theme.of(context);
      final perms = prepared.script.permissions;
      final summary = perms.isEmpty
          ? '原生卡脚本（逐会话授权后运行）'
          : '原生卡脚本 · 权限：${perms.join('、')}';
      return ColoredBox(
        color: theme.colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _authorizing ? null : _authorizeAndStart,
                child: Text(_authorizing ? '启用中' : '启用脚本'),
              ),
            ],
          ),
        ),
      );
    }
    if (!_failed) return const SizedBox.shrink();
    return TextButton(
      onPressed: () => setState(_restart),
      child: const Text('原生卡脚本未能载入，重试'),
    );
  }
}
