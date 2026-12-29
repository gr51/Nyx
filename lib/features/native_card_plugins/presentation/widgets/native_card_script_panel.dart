// 在打开原生角色卡会话时自动启动其 ESM 生命周期，支持无头模式、可折叠/全屏 UI 槽位与随时开关。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/models/nyx_card_script_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';

import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';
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
  /// 按 `sessionId::characterId` 记住用户手动关闭的原生卡脚本状态，切走会话再切回不自动重启。
  static final Set<String> _pausedSessions = <String>{};

  LocalPluginRuntime? _runtime;
  _PreparedCardScript? _prepared;
  int _generation = 0;
  bool _failed = false;
  bool _paused = false;
  bool _expanded = true;
  bool _fullscreen = false;

  String get _pauseKey =>
      '${widget.model.currentSession?.id ?? ''}::${widget.characterId}';

  bool _current(int generation) =>
      mounted &&
      _generation == generation &&
      widget.host.isCurrent &&
      widget.model.currentSession?.character.id == widget.characterId;

  @override
  void initState() {
    super.initState();
    _paused = _pausedSessions.contains(_pauseKey);
    _restart();
  }

  @override
  void didUpdateWidget(NativeCardScriptPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.host, widget.host) ||
        !identical(oldWidget.model, widget.model) ||
        oldWidget.characterId != widget.characterId ||
        !identical(oldWidget.blueprint, widget.blueprint) ||
        !identical(oldWidget.repository, widget.repository)) {
      if (!identical(oldWidget.host, widget.host) ||
          oldWidget.characterId != widget.characterId) {
        _paused = _pausedSessions.contains(_pauseKey);
      }
      _restart();
    }
  }

  void _restart() {
    _generation++;
    _runtime?.dispose();
    _runtime = null;
    _prepared = null;
    _failed = false;
    _fullscreen = false;
    final generation = _generation;
    if (_current(generation)) unawaited(_load(generation));
  }

  Future<Map<String, Uint8List>> _loadSharedOfflineAssets() async {
    final Object? repo = widget.repository is CharacterOfflineAssetRepository
        ? widget.repository
        : widget.host.characters is CharacterOfflineAssetRepository
        ? widget.host.characters
        : null;
    if (repo is! CharacterOfflineAssetRepository) return const {};
    try {
      return await repo.loadOfflineAssets(widget.characterId);
    } on Object {
      return const {};
    }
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
      final offlineAssets = await _loadSharedOfflineAssets();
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
      // 运行时共享包内根素材，消除立绘/图片在根 assets 与 native/ 之间重复存放。
      final runtimeFiles = <String, List<int>>{...files};
      for (final entry in offlineAssets.entries) {
        final path = entry.key;
        if (localPluginAssetPath.hasMatch(path) &&
            !runtimeFiles.containsKey(path)) {
          runtimeFiles[path] = entry.value;
        }
        final prefixed = 'assets/$path';
        if (localPluginAssetPath.hasMatch(prefixed) &&
            !runtimeFiles.containsKey(prefixed)) {
          runtimeFiles[prefixed] = entry.value;
        }
      }
      final pluginId =
          'nyx-card-script-${sha256.convert(utf8.encode(widget.characterId)).toString().substring(0, 24)}';
      final defaultSlots = <PluginSlotId>{
        if (script.permissions.contains('ui.render') ||
            script.ui.mode == NyxCardScriptUiMode.panel) ...{
          PluginSlotId.composerSuggestions,
          PluginSlotId.composerLeading,
          PluginSlotId.composerTrailing,
          PluginSlotId.composerToolbar,
          PluginSlotId.chatStatusHud,
          PluginSlotId.chatAppBarActions,
          PluginSlotId.chatOverlay,
          PluginSlotId.stageOverlay,
          PluginSlotId.messageAfterContent,
          PluginSlotId.messageInlineCard,
          PluginSlotId.messageActionMenu,
        },
      };
      final release = NyxPluginRelease(
        manifest: PluginManifestV2(
          id: pluginId,
          name: widget.name,
          version: '1.0.0',
          minAppVersion: '0.0.0',
          contributions: script.contributions == null
              ? PluginContributionManifest(slots: defaultSlots)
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
        files: Map.unmodifiable(runtimeFiles),
        release: release,
        grant: grant,
      );
      final token = widget.model.captureSettings();
      if (token == null || !_current(generation)) return;
      _expanded = script.ui.initiallyExpanded;
      final persistedPaused = await widget.host.readCardScriptPaused(
        pluginId: pluginId,
        digest: digest,
      );
      if (!_current(generation)) return;
      if (_paused || persistedPaused) {
        _pausedSessions.add(_pauseKey);
        setState(() {
          _paused = true;
          _prepared = prepared;
        });
        return;
      }
      await _ensureGrantAndStart(generation, prepared);
    } catch (_) {
      if (_current(generation)) setState(() => _failed = true);
    }
  }

  Future<void> _ensureGrantAndStart(
    int generation,
    _PreparedCardScript prepared,
  ) async {
    final token = widget.model.captureSettings();
    if (token == null || !_current(generation)) return;
    var activeEpoch = token.epoch;
    if (!widget.model.isPluginGrantActive(token, prepared.grant)) {
      final session = widget.model.currentSession;
      if (session != null) {
        try {
          await widget.model.setPluginGrants(token, [
            ...session.pluginGrants.where(
              (item) => item.id != prepared.grant.id,
            ),
            prepared.grant,
          ]);
        } on Object {
          // 持久化授权失败时不阻塞当前会话的原生卡脚本运行。
        }
        if (!_current(generation)) return;
        activeEpoch = widget.model.captureSettings()?.epoch ?? activeEpoch;
      }
    }
    _startRuntime(generation, prepared, epoch: activeEpoch);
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
    unawaited(runtime.start());
    setState(() {
      _prepared = prepared;
      _runtime = runtime;
    });
  }

  void _pauseScript() {
    _generation++;
    _runtime?.dispose();
    _runtime = null;
    _pausedSessions.add(_pauseKey);
    final prepared = _prepared;
    if (prepared != null) {
      unawaited(
        widget.host.writeCardScriptPaused(
          pluginId: prepared.release.manifest.id,
          digest: prepared.release.digest,
          paused: true,
        ),
      );
    }
    setState(() {
      _paused = true;
      _fullscreen = false;
    });
  }

  void _resumeScript() {
    _pausedSessions.remove(_pauseKey);
    final prepared = _prepared;
    if (prepared == null) {
      setState(() => _paused = false);
      _restart();
      return;
    }
    unawaited(
      widget.host.writeCardScriptPaused(
        pluginId: prepared.release.manifest.id,
        digest: prepared.release.digest,
        paused: false,
      ),
    );
    _generation++;
    final generation = _generation;
    setState(() => _paused = false);
    unawaited(_ensureGrantAndStart(generation, prepared));
  }

  @override
  void dispose() {
    _generation++;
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
              child: Text(
                NyxStrings.tr(
                  context,
                  '原生卡后台脚本未能运行，重试',
                  'Native card background script failed to run. Retry.',
                ),
              ),
            );
          },
        );
      }
      final viewportHeight = MediaQuery.sizeOf(context).height;
      final targetHeight = _fullscreen
          ? (viewportHeight * 0.78).clamp(64.0, 1200.0)
          : ui.height;
      final panel = PluginRuntimePanel(
        runtime: runtime,
        height: targetHeight,
        compact: true,
        loadingLabel: NyxStrings.tr(
          context,
          '正在加载卡片界面',
          'Loading card interface',
        ),
        failedLabel: NyxStrings.tr(
          context,
          '卡片界面未能运行',
          'Card interface failed to run',
        ),
        unreadyLabel: NyxStrings.tr(
          context,
          '卡片界面尚未就绪',
          'Card interface is not ready yet',
        ),
      );
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      final corners = BorderRadius.circular(_fullscreen ? 0 : 18);
      final header = Material(
        color: colors.surfaceContainerLow.withValues(
          alpha: isDark ? 0.92 : 0.94,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: ui.collapsible,
                      label: ui.collapsible
                          ? (_expanded
                                ? NyxStrings.tr(
                                    context,
                                    '收起卡片脚本',
                                    'Collapse card script',
                                  )
                                : NyxStrings.tr(
                                    context,
                                    '展开卡片脚本',
                                    'Expand card script',
                                  ))
                          : null,
                      child: InkWell(
                        onTap: ui.collapsible
                            ? () => setState(() {
                                _expanded = !_expanded;
                                if (!_expanded) _fullscreen = false;
                              })
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.extension_outlined,
                                size: 15,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  '${widget.name} · ${NyxStrings.tr(
                                    context,
                                    '卡片脚本',
                                    'Card script',
                                  )}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (ui.collapsible) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  _expanded
                                      ? Icons.keyboard_arrow_down_rounded
                                      : Icons.keyboard_arrow_up_rounded,
                                  size: 18,
                                  color: colors.onSurfaceVariant.withValues(
                                    alpha: 0.72,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _fullscreen
                        ? NyxStrings.tr(context, '退出全屏', 'Exit full screen')
                        : NyxStrings.tr(
                            context,
                            '展开全屏',
                            'Expand to full screen',
                          ),
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    onPressed: () => setState(() {
                      _fullscreen = !_fullscreen;
                      if (_fullscreen) _expanded = true;
                    }),
                    icon: Icon(
                      _fullscreen
                          ? Icons.close_fullscreen_rounded
                          : Icons.open_in_full_rounded,
                      color: _fullscreen
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  IconButton(
                    tooltip: NyxStrings.tr(context, '关闭卡片脚本', 'Close card script'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    onPressed: _pauseScript,
                    icon: Icon(
                      Icons.power_settings_new_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
      );
      final showBody = _expanded || !ui.collapsible;
      final panelContent = LayoutBuilder(
        builder: (context, constraints) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            header,
            if (showBody)
              constraints.hasBoundedHeight
                  ? Flexible(fit: FlexFit.loose, child: panel)
                  : panel,
          ],
        ),
      );
      if (_fullscreen) return panelContent;
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: corners,
          border: Border.all(
            color: colors.outlineVariant.withValues(
              alpha: isDark ? 0.36 : 0.55,
            ),
            width: 0.75,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: corners, child: panelContent),
      );
    }
    if (prepared != null && runtime == null && _paused && !_failed) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Material(
          color: colors.surfaceContainerLow.withValues(
            alpha: isDark ? 0.88 : 0.94,
          ),
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.outlineVariant.withValues(
                alpha: isDark ? 0.36 : 0.55,
              ),
              width: 0.75,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _resumeScript,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.extension_outlined,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    NyxStrings.tr(context, '恢复卡片脚本', 'Enable card script'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (!_failed) return const SizedBox.shrink();
    return TextButton(
      onPressed: () => setState(_restart),
      child: Text(
        NyxStrings.tr(
          context,
          '原生卡脚本未能载入，重试',
          'Native card script failed to load. Retry.',
        ),
      ),
    );
  }
}
