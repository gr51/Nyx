// 为当前会话按精确包摘要启用或停用已安装插件，不安装、不卸载、不改共享插件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../widgets/chat_plugin_generation_settings.dart';
import '../widgets/chat_plugin_settings_section.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadFailed = false);
    try {
      final installed = await widget.repository.listInstalled();
      if (!mounted) return;
      setState(() => _installed = installed);
      await _enableRequired(installed);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  ChatPluginGrant _grantFor(PluginInstallation value) => ChatPluginGrant(
    id: value.manifest.id,
    digest: value.digest,
    capabilities: [
      for (final item in value.grantedCapabilities)
        if (value.manifest.capabilities.contains(item) &&
            ChatPluginGrant.supportedCapabilities.contains(item.id))
          item.id,
    ],
  );

  Future<void> _enableRequired(List<PluginInstallation> installed) async {
    final required = widget.requiredPluginId;
    if (_requiredHandled || required == null || required.isEmpty) return;
    _requiredHandled = true;
    final target = installed.where((item) => item.manifest.id == required).firstOrNull;
    if (target == null) {
      _say('角色卡需要插件「$required」，请先在工坊安装');
      return;
    }
    final enabledIds = {for (final grant in widget.grants) grant.id};
    final dependencies = <String, PluginInstallation>{
      for (final item in installed) item.manifest.id: item,
    };
    final toEnable = <PluginInstallation>[];
    void visit(PluginInstallation item) {
      if (enabledIds.contains(item.manifest.id) ||
          toEnable.any((value) => value.manifest.id == item.manifest.id)) {
        return;
      }
      for (final dependencyId in _dependencies(item)) {
        final dependency = dependencies[dependencyId];
        if (dependency != null) visit(dependency);
      }
      toEnable.add(item);
    }
    visit(target);
    if (toEnable.isEmpty) return;
    await _apply([
      ...widget.grants,
      for (final item in toEnable)
        if (_canRun(item)) _grantFor(item),
    ]);
  }

  bool _canRun(PluginInstallation value) =>
      value.manifest.capabilities.isNotEmpty;

  Future<void> _apply(List<ChatPluginGrant> next) async {
    if (_saving || !widget.canChange) return;
    if (next.length > ChatPluginGrant.maxPerSession) {
      _say('每个会话最多启用 ${ChatPluginGrant.maxPerSession} 个插件');
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.onChanged(next);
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
    if (!saved) _say('会话插件授权未保存，请重试');
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      duration: const Duration(days: 1),
      behavior: SnackBarBehavior.floating,
      showCloseIcon: true,
    ),
  );

  Future<void> _toggle(PluginInstallation value, bool enabled) async {
    final id = value.manifest.id;
    final removed = {id};
    if (!enabled) {
      final names = {
        for (final item in _installed ?? const <PluginInstallation>[])
          item.manifest.id: item.manifest.name,
      };
      final enabledIds = {for (final grant in widget.grants) grant.id};
      final dependents = dependentPlugins(id, {
        for (final item in _installed ?? const <PluginInstallation>[])
          if (enabledIds.contains(item.manifest.id))
            item.manifest.id: _dependencies(item),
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

  Future<bool> _confirmCascade(String name, List<String> dependents) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('停用 $name'),
          content: SingleChildScrollView(
            child: Text('以下插件依赖它，将一并停用：\n${dependents.join('\n')}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('一并停用'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final installed = _installed;
    final enabled = widget.canChange && !_saving;
    final installedIds = {
      for (final value in installed ?? const []) value.manifest.id,
    };
    final missingGrants = [
      for (final grant in widget.grants)
        if (!installedIds.contains(grant.id)) grant,
    ];
    return Theme(
      data: theme.copyWith(
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
      child: Scaffold(
        appBar: AppBar(title: const Text('会话插件')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (widget.registry case final registry?)
                ChatPluginSettingsSection(
                  key: ObjectKey(registry),
                  registry: registry,
                ),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ChatPluginGenerationSettings(
                  policy: widget.generationPolicy,
                  enabled:
                      widget.canChangeGeneration &&
                      !_saving &&
                      widget.generationPolicy != null &&
                      widget.onGenerationModeChanged != null,
                  onChanged: (mode, {required expected}) async =>
                      widget.onGenerationModeChanged?.call(
                        mode,
                        expected: expected,
                      ) ??
                      false,
                ),
              ),
              const SizedBox(height: 16),
              if (_loadFailed)
                NyxNoticeBanner(
                  message: '未能读取已安装插件',
                  actions: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size.square(
                          kMinInteractiveDimension,
                        ),
                      ),
                      onPressed: _load,
                      child: const Text('重试'),
                    ),
                  ],
                )
              else if (installed == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                if (installed.isEmpty && widget.grants.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        '暂无包插件，可在工坊安装',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                if (missingGrants.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Semantics(
                      header: true,
                      child: Text(
                        '已失效授权',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (index, grant) in missingGrants.indexed) ...[
                          if (index > 0) const Divider(height: 1, indent: 16),
                          ListTile(
                            key: ValueKey('chat-plugin-missing-${grant.id}'),
                            minTileHeight: kMinInteractiveDimension,
                            title: const Text('插件已卸载'),
                            subtitle: Text(grant.id),
                            trailing: IconButton(
                              tooltip: '移除授权',
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(
                                  kMinInteractiveDimension,
                                ),
                              ),
                              onPressed: enabled
                                  ? () => _apply([
                                      for (final other in widget.grants)
                                        if (other.id != grant.id) other,
                                    ])
                                  : null,
                              icon: const Icon(Icons.link_off_rounded),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (installed.isNotEmpty) const SizedBox(height: 16),
                ],
                if (installed.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Semantics(
                      header: true,
                      child: Text(
                        '已安装插件',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (index, value) in installed.indexed) ...[
                          if (index > 0) const Divider(height: 1, indent: 16),
                          _tile(value, enabled),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  static List<String> _dependencies(PluginInstallation value) =>
      installationDependencyIds(value.manifest.contributions);

  Widget _tile(PluginInstallation value, bool enabled) {
    final manifest = value.manifest;
    final missing = missingDependencies(_dependencies(value), {
      for (final grant in widget.grants) grant.id,
    });
    final exact = _grantFor(value);
    final active = widget.grants.contains(exact);
    final outdated =
        !active && widget.grants.any((grant) => grant.id == manifest.id);
    final runnable = _canRun(value);
    final permissions = [for (final item in manifest.capabilities) item.label]
        .join('、');
    return SwitchListTile(
      key: ValueKey('chat-plugin-${manifest.id}'),
      minTileHeight: kMinInteractiveDimension,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      title: Text(manifest.name),
      subtitle: Text(
        !runnable
            ? '未声明会话能力，无法在会话中运行'
            : missing.isNotEmpty && !active
            ? '需先启用：${missing.join('、')}'
            : outdated
            ? '插件已更新，重新启用后生效'
            : permissions.isEmpty
            ? manifest.version
            : '${manifest.version} · $permissions',
      ),
      value: active,
      onChanged:
          enabled &&
              (runnable || active || outdated) &&
              (active || missing.isEmpty)
          ? (next) => _toggle(value, next)
          : null,
    );
  }
}
