// 在打开原生角色卡会话时自动启动其 ESM 生命周期，并提供独立的互动弹窗。
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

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
  LocalPluginRuntime? _runtime;
  _PreparedCardScript? _prepared;
  int _generation = 0;
  bool _failed = false;
  bool _panelOpen = false;
  bool _wasModelBusy = false;

  bool _current(int generation) =>
      mounted &&
      _generation == generation &&
      widget.host.isCurrent &&
      widget.model.currentSession?.character.id == widget.characterId;

  @override
  void initState() {
    super.initState();
    _wasModelBusy = widget.model.busy;
    widget.model.addListener(_onModelChanged);
    _restart();
  }

  @override
  void didUpdateWidget(NativeCardScriptPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model)) {
      oldWidget.model.removeListener(_onModelChanged);
      _wasModelBusy = widget.model.busy;
      widget.model.addListener(_onModelChanged);
    }
    if (!identical(oldWidget.host, widget.host) ||
        !identical(oldWidget.model, widget.model) ||
        oldWidget.characterId != widget.characterId ||
        !identical(oldWidget.blueprint, widget.blueprint) ||
        !identical(oldWidget.repository, widget.repository)) {
      _restart();
    }
  }

  void _onModelChanged() {
    final isBusy = widget.model.busy;
    final becameBusy = !_wasModelBusy && isBusy;
    _wasModelBusy = isBusy;
    if (!mounted || !becameBusy) return;
    final ui = _prepared?.script.ui;
    if (ui == null || ui.mode != NyxCardScriptUiMode.panel) return;
    _closePanelAfterFrame();
  }

  void _restart() {
    _closePanelAfterFrame();
    _generation++;
    _runtime?.dispose();
    _runtime = null;
    _prepared = null;
    _failed = false;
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
      if (!_current(generation)) return;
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

  Future<void> _notifyPanelOpened(LocalPluginRuntime runtime) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      if (!mounted ||
          !_panelOpen ||
          !identical(_runtime, runtime) ||
          runtime.state.value == PluginRuntimeState.disposed) {
        return;
      }
      if (runtime.state.value == PluginRuntimeState.ready) {
        try {
          await runtime.publishSdk({'type': 'interactive_panel_opened'});
        } on Object {}
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  void _openPanel() {
    final runtime = _runtime;
    final prepared = _prepared;
    if (_panelOpen ||
        runtime == null ||
        prepared?.script.ui.mode != NyxCardScriptUiMode.panel) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _panelOpen = true);
    unawaited(_notifyPanelOpened(runtime));
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => _buildFloatingPanel(dialogContext, runtime),
      ).whenComplete(() {
        if (mounted && _panelOpen) {
          setState(() => _panelOpen = false);
        }
      }),
    );
  }

  void _closePanel() {
    if (!_panelOpen) return;
    Navigator.of(context, rootNavigator: true).maybePop();
  }

  void _closePanelAfterFrame() {
    if (!_panelOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _panelOpen) _closePanel();
    });
  }

  @override
  void dispose() {
    _generation++;
    widget.model.removeListener(_onModelChanged);
    _runtime?.dispose();
    super.dispose();
  }

  Widget _buildRuntimeSurface(
    BuildContext context,
    LocalPluginRuntime runtime,
    double height,
  ) {
    return PluginRuntimePanel(
      runtime: runtime,
      height: height,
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
  }

  Widget _buildPanelHeader({
    required BuildContext context,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: colors.surfaceContainerLow.withValues(
        alpha: isDark ? 0.96 : 0.98,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.extension_outlined,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${widget.name} · ${NyxStrings.tr(context, '互动面板', 'Interactive panel')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: NyxStrings.tr(
                context,
                '收起互动面板',
                'Collapse interactive panel',
              ),
              constraints: const BoxConstraints.tightFor(
                width: 46,
                height: 46,
              ),
              padding: EdgeInsets.zero,
              iconSize: 20,
              onPressed: _closePanel,
              icon: Icon(
                Icons.close_rounded,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingPanel(
    BuildContext context,
    LocalPluginRuntime runtime,
  ) {
    return SafeArea(
      child: Dialog(
        insetPadding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(maxWidth: double.infinity),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final media = MediaQuery.of(context);
            final availableHeight = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : media.size.height;
            final height = availableHeight.clamp(0.0, 1600.0).toDouble();
            return SizedBox(
              width: double.infinity,
              height: height,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Column(
                  children: [
                    _buildPanelHeader(context: context),
                    Divider(
                      height: 1,
                      thickness: 0.75,
                      color: Theme.of(context)
                          .colorScheme
                          .outlineVariant
                          .withValues(alpha: 0.45),
                    ),
                    Expanded(
                      child: _buildRuntimeSurface(
                        context,
                        runtime,
                        math.max(0.0, height - 50).toDouble(),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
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
      if (_panelOpen) return const SizedBox(height: 62);
    }
    if (runtime != null &&
        prepared != null &&
        prepared.script.ui.mode == NyxCardScriptUiMode.panel &&
        !_panelOpen &&
        !_failed) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          heightFactor: 1,
          child: Material(
            color: colors.surfaceContainerLow.withValues(
              alpha: isDark ? 0.94 : 0.98,
            ),
            elevation: isDark ? 2 : 1,
            shape: StadiumBorder(
              side: BorderSide(
                color: colors.primary.withValues(alpha: isDark ? 0.45 : 0.35),
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _openPanel,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.extension_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        NyxStrings.tr(
                          context,
                          '打开互动面板',
                          'Open interactive panel',
                        ),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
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
