// 为当前会话按精确包摘要启用或停用已安装插件，不安装、不卸载、不改共享插件。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_registry_list.dart'
    show pluginCapabilityGlyph;
import 'package:nyx/features/plugins/presentation/widgets/plugin_settings_view.dart';
import 'package:nyx/features/plugins/public/nyx_plugin_public.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/services/chat_plugin_authorization.dart';
import '../widgets/chat_plugin_generation_settings.dart';
import '../widgets/chat_plugin_settings_section.dart';

IconData _sessionPluginGlyph({
  Iterable<String> capabilityIds = const [],
  Map<String, Object?>? contributions,
  bool isAppProvided = true,
}) {
  final rawSlots = contributions?['slots'];
  final slots = rawSlots is List ? rawSlots.whereType<String>() : const <String>[];
  return pluginCapabilityGlyph(
    capabilityIds: capabilityIds,
    slots: slots,
    isAppProvided: isAppProvided,
  );
}

class ChatPluginsPage extends StatefulWidget {
  const ChatPluginsPage({
    super.key,
    required this.repository,
    required this.grants,
    required this.canChange,
    required this.onChanged,
    this.registry,
    this.requiredPluginId,
    this.generationPolicy,
    this.canChangeGeneration = false,
    this.onGenerationModeChanged,
  });

  final PluginPackageRepository repository;
  final List<ChatPluginGrant> grants;
  final bool canChange;

  /// 授权落盘成功才返回 true；失败时会话保持原授权。
  final Future<bool> Function(List<ChatPluginGrant>) onChanged;
  final NyxPluginRuntimeRegistry? registry;

  /// 从角色卡依赖预检进入时，自动定位并启用这个插件。
  final String? requiredPluginId;
  final PluginSessionPolicy? generationPolicy;
  final bool canChangeGeneration;
  final Future<bool> Function(
    PluginGenerationMode mode, {
    required PluginGenerationMode expected,
  })?
  onGenerationModeChanged;

  @override
  State<ChatPluginsPage> createState() => _ChatPluginsPageState();
}

class _ChatPluginsPageState extends State<ChatPluginsPage> {
  List<PluginInstallation>? _installed;
  bool _loadFailed = false;
  bool _saving = false;
  bool _requiredHandled = false;
  bool _showDisabledGroup = false;
  int _loadSerial = 0;
  Map<String, Map<String, PluginInstallation>> _retained = const {};

  PluginInstallationRepository? get _installationRepository =>
      widget.repository is PluginInstallationRepository
      ? widget.repository as PluginInstallationRepository
      : null;

  @override
  void initState() {
    super.initState();
    final snapshot = _installationRepository?.installedSnapshot;
    if (snapshot != null && snapshot.isNotEmpty) {
      _installed = snapshot;
    }
    _installationRepository?.addListener(_onInstallationsChanged);
    _load();
  }

  @override
  void didUpdateWidget(ChatPluginsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.repository, widget.repository)) {
      if (_installationRepository == null &&
          (oldWidget.grants.length != widget.grants.length ||
              !oldWidget.grants.every(widget.grants.contains))) {
        _load();
      }
      return;
    }
    final previous = oldWidget.repository;
    if (previous is PluginInstallationRepository) {
      previous.removeListener(_onInstallationsChanged);
    }
    _installationRepository?.addListener(_onInstallationsChanged);
    _installed = null;
    _retained = const {};
    _requiredHandled = false;
    _load();
  }

  @override
  void dispose() {
    _installationRepository?.removeListener(_onInstallationsChanged);
    super.dispose();
  }

  void _onInstallationsChanged() {
    final installations = _installationRepository;
    if (installations != null) {
      setState(() => _installed = installations.installedSnapshot);
    }
  }

  Future<void> _load() async {
    final repository = widget.repository;
    final serial = ++_loadSerial;
    setState(() => _loadFailed = false);
    try {
      final installed = await repository.listInstalled();
      if (!mounted ||
          serial != _loadSerial ||
          !identical(widget.repository, repository)) {
        return;
      }
      final retained = <String, Map<String, PluginInstallation>>{
        for (final item in installed) item.manifest.id: {item.digest: item},
      };
      if (repository is! PluginInstallationRepository) {
        for (final grant in widget.grants) {
          if (grant.isNativeCardGrant ||
              retained[grant.id]?[grant.digest] != null) {
            continue;
          }
          try {
            final version = await repository.readInstalledVersion(
              grant.id,
              grant.digest,
            );
            if (version.manifest.id == grant.id &&
                version.digest == grant.digest) {
              (retained[grant.id] ??= {})[grant.digest] = version;
            }
          } on Object {
            // 精确授权版不可读时保留授权，统一呈现为不可运行，不回退到新版。
          }
          if (!mounted ||
              serial != _loadSerial ||
              !identical(widget.repository, repository)) {
            return;
          }
        }
      }
      setState(() {
        _installed = installed;
        _retained = retained;
      });
      await _enableRequired(installed);
    } catch (_) {
      if (mounted &&
          serial == _loadSerial &&
          identical(widget.repository, repository)) {
        setState(() => _loadFailed = true);
      }
    }
  }

  ChatPluginAuthorization _resolve(
    Iterable<ChatPluginGrant> grants,
    List<PluginInstallation> installed,
  ) {
    final repo = _installationRepository;
    final effectiveGrants = repo == null
        ? grants
        : ChatPluginAuthorization.migrateBundledGrants(grants, repo);
    return ChatPluginAuthorization.resolve(
      grants: effectiveGrants,
      installed: installed,
      enabled: repo?.enabledInstallations ?? installed,
      retained: repo?.retainedInstallations ?? _retained,
    );
  }

  ChatPluginGrant _grantFor(PluginInstallation value) =>
      ChatPluginAuthorization.grantFor(value);

  Future<void> _enableRequired(List<PluginInstallation> installed) async {
    final required = widget.requiredPluginId;
    if (_requiredHandled || required == null || required.isEmpty) return;
    _requiredHandled = true;
    final target = installed
        .where((item) => item.manifest.id == required)
        .firstOrNull;
    if (target == null) {
      _say(
        NyxStrings.tr(
          context,
          '角色卡需要插件「$required」，请先在插件中心安装',
          'Character card requires plugin "$required". Install it in Plugin Center first.',
        ),
      );
      return;
    }
    final workshop = _workshopIds(installed);
    final enabledIds = {
      for (final grant in _resolve(widget.grants, installed).grants) grant.id,
    };
    if (enabledIds.contains(required)) return;
    final dependencies = <String, PluginInstallation>{
      for (final item in installed) item.manifest.id: item,
    };
    final toEnable = <PluginInstallation>[];
    final visited = <String>{};
    void visit(PluginInstallation item) {
      if (enabledIds.contains(item.manifest.id) ||
          !visited.add(item.manifest.id)) {
        return;
      }
      for (final dependencyId in _dependencies(item)) {
        final dependency = dependencies[dependencyId];
        if (dependency != null) visit(dependency);
      }
      toEnable.add(item);
    }

    visit(target);
    if (toEnable.any((item) => !workshop.contains(item.manifest.id))) {
      _say(
        NyxStrings.tr(
          context,
          '请先在插件中心启用所需插件及其依赖',
          'Enable the required plugin and its dependencies in Plugin Center first.',
        ),
      );
      return;
    }
    if (toEnable.any((item) => !_canRun(item))) {
      _say(
        NyxStrings.tr(
          context,
          '所需插件未声明可运行的会话能力',
          'Required plugin declares no runnable session capabilities.',
        ),
      );
      return;
    }
    final replaced = {for (final item in toEnable) item.manifest.id};
    await _apply([
      for (final grant in widget.grants)
        if (!replaced.contains(grant.id)) grant,
      for (final item in toEnable) _grantFor(item),
    ]);
  }

  bool _canRun(PluginInstallation value) =>
      value.manifest.abiVersion == PluginApi.abiVersionV2 ||
      value.manifest.capabilities.isNotEmpty;

  Set<String> _workshopIds(List<PluginInstallation> installed) =>
      (_installationRepository?.enabledInstallations ?? installed)
          .map((item) => item.manifest.id)
          .toSet();

  Future<void> _apply(List<ChatPluginGrant> next) async {
    if (_saving || !widget.canChange) return;
    if (next.length > ChatPluginGrant.maxPerSession) {
      _say(
        NyxStrings.tr(
          context,
          '每个会话最多启用 ${ChatPluginGrant.maxPerSession} 个插件',
          'Up to ${ChatPluginGrant.maxPerSession} plugins per session',
        ),
      );
      return;
    }
    final List<ChatPluginGrant> validated;
    try {
      validated = ChatPluginGrant.validated(next);
    } on FormatException {
      _say(
        NyxStrings.tr(
          context,
          '会话插件授权无效，请重新选择',
          'Invalid session plugin grant. Please select again.',
        ),
      );
      return;
    }
    final previous = widget.grants;
    final added = validated.where((grant) => !previous.contains(grant));
    final resolved = _resolve(validated, _installed ?? const []);
    if (added.any((grant) => !resolved.allows(grant))) {
      _say(
        NyxStrings.tr(
          context,
          '插件或依赖不可用，请检查插件中心启用状态',
          'Plugin or dependency unavailable. Check Plugin Center status.',
        ),
      );
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.onChanged(validated);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: '会话插件设置',
          context: ErrorDescription('保存会话插件授权失败'),
        ),
      );
      saved = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      _say(
        NyxStrings.tr(
          context,
          '会话插件授权未保存，请重试',
          'Could not save session plugin grants. Please try again.',
        ),
      );
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      duration: const Duration(seconds: 4),
      behavior: SnackBarBehavior.floating,
      showCloseIcon: true,
    ),
  );

  Future<void> _openPluginCenter() async {
    final repo = _installationRepository;
    if (repo == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PluginsPage(repository: repo)),
    );
    if (mounted) await _load();
  }

  Future<void> _toggle(PluginInstallation value, bool enabled) async {
    HapticFeedback.selectionClick();
    final id = value.manifest.id;
    final removed = {id};
    if (!enabled) {
      final names = {
        for (final item in _installed ?? const <PluginInstallation>[])
          item.manifest.id: item.manifest.name,
      };
      final installed = _installed ?? const <PluginInstallation>[];
      final authorization = _resolve(widget.grants, installed);
      final dependents = dependentPlugins(id, {
        for (final grant in widget.grants)
          if (authorization.installations[grant.id] case final item?)
            grant.id: _dependencies(item),
      });
      if (dependents.isNotEmpty) {
        final confirmed = await _confirmCascade(value.manifest.name, [
          for (final other in dependents) names[other] ?? other,
        ]);
        if (!confirmed || !mounted) return;
        removed.addAll(dependents);
      }
    }
    await _apply([
      for (final grant in widget.grants)
        if (!removed.contains(grant.id)) grant,
      if (enabled && _canRun(value)) _grantFor(value),
    ]);
  }

  Future<void> _removeGrant(String id) async {
    await _apply([
      for (final grant in widget.grants)
        if (grant.id != id) grant,
    ]);
  }

  Future<bool> _confirmCascade(String name, List<String> dependents) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) {
          final s = NyxStrings.of(context);
          final list = dependents.join('\n');
          return AlertDialog(
            title: Text(s.text('停用 $name', 'Disable $name')),
            content: SingleChildScrollView(
              child: Text(
                s.text(
                  '以下插件依赖它，将一并停用：\n$list',
                  'The following plugins depend on it and will also be disabled:\n$list',
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.text('一并停用', 'Disable all')),
              ),
            ],
          );
        },
      ) ??
      false;

  void _openPluginSettingsSheet({
    required IconData glyph,
    required String title,
    required NyxPluginSettings settings,
    required bool enabled,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _ChatPluginSettingsSheet(
        glyph: glyph,
        title: title,
        settings: settings,
        enabled: enabled,
      ),
    );
  }

  NyxPluginSettings? _declaredSettingsFor(
    PluginInstallation value,
    ChatPluginGrant? saved,
  ) {
    final registry = widget.registry;
    if (registry == null || saved == null) return null;
    final host = registry.contextFor(value.manifest.id);
    if (host == null ||
        !host.isCurrent ||
        host.release.digest != saved.digest ||
        host.settings.fields.isEmpty) {
      return null;
    }
    return host.settings;
  }

  static List<String> _dependencies(PluginInstallation value) =>
      installationDependencyIds(value.manifest.contributions);

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final installed = _installed;
    final enabled = widget.canChange && !_saving;
    final workshop = _workshopIds(installed ?? const []);
    final authorization = _resolve(widget.grants, installed ?? const []);
    final enabledIds = {
      for (final grant in authorization.grants) grant.id,
    };
    final installedIds = {
      for (final value in installed ?? const []) value.manifest.id,
    };
    final missingGrants = [
      for (final grant in widget.grants)
        if (!grant.isNativeCardGrant && !installedIds.contains(grant.id)) grant,
    ];

    final availablePlugins = <PluginInstallation>[];
    final disabledInCenter = <PluginInstallation>[];
    if (installed != null) {
      for (final item in installed) {
        if (workshop.contains(item.manifest.id)) {
          availablePlugins.add(item);
        } else {
          disabledInCenter.add(item);
        }
      }
      // 保持插件中心优先级顺序，仅将当前会话已开启的排在前面。
      availablePlugins.sort((a, b) {
        final aOn = enabledIds.contains(a.manifest.id) ? 0 : 1;
        final bOn = enabledIds.contains(b.manifest.id) ? 0 : 1;
        return aOn.compareTo(bOn);
      });
    }

    Widget buildBody() {
      final registry = widget.registry;
      Widget buildList() => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          if (_loadFailed)
            NyxNoticeBanner(
              message: s.text('未能读取已安装插件', 'Could not load installed plugins'),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size.square(kMinInteractiveDimension),
                  ),
                  onPressed: _load,
                  child: Text(s.retry),
                ),
              ],
            )
          else if (installed == null)
            const NyxListSkeleton(
              itemCount: 4,
              showLeadingAvatar: true,
              padding: EdgeInsets.only(top: 4),
            )
          else ...[
            if (installed.isEmpty && widget.grants.isEmpty)
              _SurfaceCard(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.text('尚未安装任何插件', 'No plugins installed'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.text(
                          '前往插件中心安装或启用插件后，即可在此为当前会话开启。',
                          'Install or enable plugins in Plugin Center to turn them on for this session.',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                      if (_installationRepository != null) ...[
                        const SizedBox(height: 14),
                        FilledButton.tonalIcon(
                          onPressed: _openPluginCenter,
                          icon: const Icon(Icons.extension_outlined, size: 18),
                          label: Text(
                            s.text('前往插件中心', 'Open Plugin Center'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (missingGrants.isNotEmpty) ...[
              _SectionTitle(
                title: s.text(
                  '已失效授权 · ${missingGrants.length}',
                  'Missing grants · ${missingGrants.length}',
                ),
              ),
              _SurfaceCard(
                child: Column(
                  children: [
                    for (final (index, grant) in missingGrants.indexed) ...[
                      if (index > 0) _RowDivider(),
                      ListTile(
                        key: ValueKey('chat-plugin-missing-${grant.id}'),
                        minTileHeight: kMinInteractiveDimension,
                        leading: const _SessionPluginAvatar(
                          glyph: Icons.widgets_outlined,
                          active: false,
                        ),
                        title: Text(s.text('插件已卸载', 'Plugin uninstalled')),
                        subtitle: Text(
                          grant.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: s.text('移除授权', 'Remove grant'),
                          onPressed: enabled
                              ? () => _removeGrant(grant.id)
                              : null,
                          icon: const Icon(Icons.link_off_rounded, size: 20),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
            ],
            if (availablePlugins.isNotEmpty) ...[
              _SectionTitle(
                title: s.text(
                  '会话中可用 · ${availablePlugins.length}',
                  'Available in session · ${availablePlugins.length}',
                ),
                trailing: enabledIds.isEmpty
                    ? null
                    : s.text(
                        '已开启 ${enabledIds.length}',
                        '${enabledIds.length} enabled',
                      ),
              ),
              _SurfaceCard(
                child: Column(
                  children: [
                    for (final (index, value) in availablePlugins.indexed) ...[
                      if (index > 0) _RowDivider(),
                      _buildAvailableRow(
                        context,
                        value: value,
                        enabled: enabled,
                        enabledIds: enabledIds,
                        authorization: authorization,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
            ] else if (installed.isNotEmpty) ...[
              _SurfaceCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        Icons.extension_off_outlined,
                        size: 20,
                        color: nyx.muted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          s.text(
                            '插件中心暂无已启用的插件',
                            'No enabled plugins in Plugin Center',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: nyx.muted,
                          ),
                        ),
                      ),
                      if (_installationRepository != null)
                        TextButton(
                          onPressed: _openPluginCenter,
                          child: Text(s.text('去启用', 'Enable')),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
            ],
            if (disabledInCenter.isNotEmpty) ...[
              _SurfaceCard(
                child: Column(
                  children: [
                    InkWell(
                      onTap: () => setState(
                        () => _showDisabledGroup = !_showDisabledGroup,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.pause_circle_outline_rounded,
                              size: 18,
                              color: nyx.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                s.text(
                                  '已在插件中心停用 · ${disabledInCenter.length}',
                                  'Disabled in Plugin Center · ${disabledInCenter.length}',
                                ),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: nyx.muted,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Text(
                              _showDisabledGroup
                                  ? s.text('收起', 'Collapse')
                                  : s.text('展开', 'Expand'),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              _showDisabledGroup
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: nyx.muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showDisabledGroup) ...[
                      Divider(
                        height: 1,
                        thickness: 0.5,
                        color: nyx.border.withValues(alpha: 0.55),
                      ),
                      for (final (index, value) in disabledInCenter.indexed) ...[
                        if (index > 0) _RowDivider(),
                        _buildDisabledRow(
                          context,
                          value: value,
                          enabled: enabled,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
            ],
          ],
          if (registry != null)
            ChatPluginSettingsSection(
              key: ObjectKey(registry),
              registry: registry,
            ),
          if (widget.generationPolicy != null)
            ChatPluginGenerationSettings(
              policy: widget.generationPolicy,
              enabled:
                  widget.canChangeGeneration &&
                  !_saving &&
                  widget.onGenerationModeChanged != null,
              onChanged: (mode, {required expected}) async =>
                  widget.onGenerationModeChanged?.call(
                    mode,
                    expected: expected,
                  ) ??
                  false,
            ),
        ],
      );

      final Widget content = registry != null
          ? StreamBuilder<int>(
              stream: registry.changes,
              initialData: registry.revision,
              builder: (context, _) => buildList(),
            )
          : buildList();

      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: content,
        ),
      );
    }

    return NyxPageScaffold(
      title: s.text('会话插件', 'Session plugins'),
      actions: [
        if (_installationRepository != null)
          NyxAppBarPrimaryAction(
            icon: NyxIcons.plugins,
            label: s.text('管理插件', 'Manage'),
            onPressed: _openPluginCenter,
          ),
      ],
      body: buildBody(),
    );
  }

  Widget _buildAvailableRow(
    BuildContext context, {
    required PluginInstallation value,
    required bool enabled,
    required Set<String> enabledIds,
    required ChatPluginAuthorization authorization,
  }) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final manifest = value.manifest;
    final missing = missingDependencies(_dependencies(value), enabledIds);
    final saved = widget.grants
        .where((grant) => grant.id == manifest.id)
        .firstOrNull;
    final active = saved != null && authorization.allows(saved);
    final runnable = _canRun(value);
    final version = authorization.installations[manifest.id] ?? value;
    final permissionCount = [
      for (final item in version.manifest.capabilities)
        if (saved == null || saved.capabilities.contains(item.id)) item,
    ].length;
    final issue = switch (authorization.issues[manifest.id]) {
      ChatPluginAuthorizationIssue.notInstalled =>
        s.text('插件已卸载', 'Plugin uninstalled'),
      ChatPluginAuthorizationIssue.globallyDisabled =>
        s.text('已在插件中心停用', 'Disabled in Plugin Center'),
      ChatPluginAuthorizationIssue.versionUnavailable => s.text(
        '授权版本不可用，请关闭后重新开启',
        'Granted version unavailable. Turn off and re-enable.',
      ),
      ChatPluginAuthorizationIssue.capabilitiesChanged => s.text(
        '授权能力已变更，请关闭后重新开启',
        'Capabilities changed. Turn off and re-enable.',
      ),
      ChatPluginAuthorizationIssue.dependencyUnavailable =>
        s.text('依赖缺失，无法运行', 'Missing dependency'),
      null => null,
    };
    final subtitle =
        issue ??
        (!runnable && !active
            ? s.text('当前不支持在会话中运行', 'Not runnable in session')
            : missing.isNotEmpty && !active
            ? s.text(
                '需先启用：${missing.join('、')}',
                'Requires: ${missing.join(', ')}',
              )
            : active && saved.digest != value.digest
            ? s.text(
                '会话版本 v${version.manifest.version}',
                'Session v${version.manifest.version}',
              )
            : permissionCount == 0
            ? 'v${version.manifest.version}'
            : s.text(
                'v${version.manifest.version} · $permissionCount 项权限',
                'v${version.manifest.version} · $permissionCount permissions',
              ));

    final settings = active ? _declaredSettingsFor(value, saved) : null;
    final canToggle =
        enabled && (saved != null || (runnable && missing.isEmpty));

    final glyph = _sessionPluginGlyph(
      capabilityIds: value.record.capabilityIds,
      contributions: manifest.contributions,
      isAppProvided: value.source == PluginSource.appProvided,
    );

    return InkWell(
      key: ValueKey('chat-plugin-${manifest.id}'),
      onTap: settings != null
          ? () => _openPluginSettingsSheet(
              glyph: glyph,
              title: manifest.name,
              settings: settings,
              enabled: enabled,
            )
          : canToggle
          ? () => _toggle(value, !active)
          : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            ExcludeSemantics(
              child: _SessionPluginAvatar(glyph: glyph, active: active),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    manifest.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: nyx.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: issue != null
                          ? theme.colorScheme.error
                          : nyx.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (settings != null) ...[
              const SizedBox(width: 4),
              IconButton(
                key: ValueKey('chat-plugin-settings-${manifest.id}'),
                tooltip: s.text('${manifest.name} 设置', '${manifest.name} settings'),
                onPressed: () => _openPluginSettingsSheet(
                  glyph: glyph,
                  title: manifest.name,
                  settings: settings,
                  enabled: enabled,
                ),
                icon: Icon(
                  Icons.tune_rounded,
                  size: 19,
                  color: nyx.muted,
                ),
              ),
            ],
            const SizedBox(width: 2),
            Semantics(
              label: s.text('${manifest.name} 开关', 'Toggle ${manifest.name}'),
              toggled: active,
              child: Switch.adaptive(
                value: active,
                onChanged: canToggle ? (next) => _toggle(value, next) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisabledRow(
    BuildContext context, {
    required PluginInstallation value,
    required bool enabled,
  }) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final manifest = value.manifest;
    final hasStaleGrant = widget.grants.any((grant) => grant.id == manifest.id);

    return Padding(
      key: ValueKey('chat-plugin-${manifest.id}'),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        children: [
          Opacity(
            opacity: 0.6,
            child: ExcludeSemantics(
              child: _SessionPluginAvatar(
                glyph: _sessionPluginGlyph(
                  capabilityIds: value.record.capabilityIds,
                  contributions: manifest.contributions,
                  isAppProvided: value.source == PluginSource.appProvided,
                ),
                active: false,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  manifest.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: nyx.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  s.text('需先在插件中心启用', 'Enable in Plugin Center first'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: nyx.muted.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
          if (hasStaleGrant)
            TextButton(
              onPressed: enabled ? () => _removeGrant(manifest.id) : null,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(s.text('移除授权', 'Remove grant')),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: nyx.border.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                s.text('已停用', 'Disabled'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: nyx.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: nyx.muted,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: style),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: style?.copyWith(
                color: nyx.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: nyx.border.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class _RowDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 0.5,
    indent: 66,
    color: context.nyx.border.withValues(alpha: 0.5),
  );
}

class _SessionPluginAvatar extends StatelessWidget {
  const _SessionPluginAvatar({required this.glyph, required this.active});

  final IconData glyph;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final bg = active
        ? nyx.accent.withValues(alpha: 0.12)
        : nyx.border.withValues(alpha: 0.32);
    final fg = active ? nyx.accent : nyx.muted;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      alignment: Alignment.center,
      child: Icon(glyph, size: 20, color: fg),
    );
  }
}

class _ChatPluginSettingsSheet extends StatefulWidget {
  const _ChatPluginSettingsSheet({
    required this.glyph,
    required this.title,
    required this.settings,
    required this.enabled,
  });

  final IconData glyph;
  final String title;
  final NyxPluginSettings settings;
  final bool enabled;

  @override
  State<_ChatPluginSettingsSheet> createState() =>
      _ChatPluginSettingsSheetState();
}

class _ChatPluginSettingsSheetState extends State<_ChatPluginSettingsSheet> {
  late Future<Map<String, Object?>> _values;
  StreamSubscription<String>? _subscription;

  @override
  void initState() {
    super.initState();
    _values = widget.settings.read();
    _subscription = widget.settings.changes.listen((_) => _reload());
  }

  void _reload() {
    if (mounted) setState(() => _values = widget.settings.read());
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _save(String key, Object? value) {
    if (!mounted || !widget.enabled) {
      throw StateError('当前无法更改插件设置');
    }
    return widget.settings.set(key, value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _SessionPluginAvatar(glyph: widget.glyph, active: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '插件选项',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: context.nyx.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              FutureBuilder<Map<String, Object?>>(
                future: _values,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return NyxNoticeBanner(
                      message: '未能读取插件设置',
                      actions: [
                        TextButton(onPressed: _reload, child: const Text('重试')),
                      ],
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: NyxListSkeleton(itemCount: 2),
                    );
                  }
                  return ExcludeFocus(
                    excluding: !widget.enabled,
                    child: AbsorbPointer(
                      absorbing: !widget.enabled,
                      child: PluginSettingsView(
                        fields: widget.settings.fields,
                        values: snapshot.requireData,
                        onChanged: _save,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
