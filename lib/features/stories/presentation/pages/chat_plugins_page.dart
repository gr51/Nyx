// 为当前会话按精确包摘要启用或停用已安装插件，不安装、不卸载、不改共享插件。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/public/nyx_plugin_public.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_settings_view.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/services/chat_plugin_authorization.dart';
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
  int _loadSerial = 0;
  Map<String, Map<String, PluginInstallation>> _retained = const {};

  PluginInstallationRepository? get _installationRepository =>
      widget.repository is PluginInstallationRepository
      ? widget.repository as PluginInstallationRepository
      : null;

  @override
  void initState() {
    super.initState();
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
      _say('角色卡需要插件「$required」，请先在工坊安装');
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
      _say('请先在工坊启用所需插件及其依赖');
      return;
    }
    if (toEnable.any((item) => !_canRun(item))) {
      _say('所需插件未声明可运行的会话能力');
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
      _say('每个会话最多启用 ${ChatPluginGrant.maxPerSession} 个插件');
      return;
    }
    final List<ChatPluginGrant> validated;
    try {
      validated = ChatPluginGrant.validated(next);
    } on FormatException {
      _say('会话插件授权无效，请重新选择');
      return;
    }
    final previous = widget.grants;
    final added = validated.where((grant) => !previous.contains(grant));
    final resolved = _resolve(validated, _installed ?? const []);
    if (added.any((grant) => !resolved.allows(grant))) {
      _say('插件或依赖不可用，请检查工坊启用状态');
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
        if (!grant.isNativeCardGrant && !installedIds.contains(grant.id))
          grant,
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
              if (widget.registry case final registry?) ...[
                _ChatPluginDeclaredSettings(
                  key: ValueKey((registry, 'declared-settings')),
                  registry: registry,
                  grants: widget.grants,
                  enabled: enabled,
                ),
                ChatPluginSettingsSection(
                  key: ObjectKey(registry),
                  registry: registry,
                ),
              ],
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
                          _tile(
                            value,
                            enabled,
                            workshop,
                            enabledIds,
                            authorization,
                          ),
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

  Widget _tile(
    PluginInstallation value,
    bool enabled,
    Set<String> workshop,
    Set<String> enabledIds,
    ChatPluginAuthorization authorization,
  ) {
    final manifest = value.manifest;
    final missing = missingDependencies(_dependencies(value), enabledIds);
    final saved = widget.grants
        .where((grant) => grant.id == manifest.id)
        .firstOrNull;
    final active = saved != null && authorization.allows(saved);
    final workshopEnabled = workshop.contains(manifest.id);
    final runnable = _canRun(value);
    final version = authorization.installations[manifest.id] ?? value;
    final permissions = [
      for (final item in version.manifest.capabilities)
        if (saved == null || saved.capabilities.contains(item.id)) item.label,
    ].join('、');
    final issue = switch (authorization.issues[manifest.id]) {
      ChatPluginAuthorizationIssue.notInstalled => '插件已卸载',
      ChatPluginAuthorizationIssue.globallyDisabled => '已在工坊停用',
      ChatPluginAuthorizationIssue.versionUnavailable =>
        '授权版本不可用，请停用后重新启用',
      ChatPluginAuthorizationIssue.capabilitiesChanged =>
        '授权能力已变更，请停用后重新启用',
      ChatPluginAuthorizationIssue.dependencyUnavailable => '依赖缺失或存在循环，无法运行',
      null => null,
    };
    return SwitchListTile(
      key: ValueKey('chat-plugin-${manifest.id}'),
      minTileHeight: kMinInteractiveDimension,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      title: Text(manifest.name),
      subtitle: Text(
        issue ??
            (!workshopEnabled
                ? '已在工坊停用'
                : !runnable && !active
                ? '未声明会话能力，无法在会话中运行'
                : missing.isNotEmpty && !active
                ? '需先启用：${missing.join('、')}'
                : active && saved.digest != value.digest
                ? '使用会话授权版本 ${version.manifest.version}'
                : permissions.isEmpty
                ? version.manifest.version
                : '${version.manifest.version} · $permissions'),
      ),
      value: saved != null,
      onChanged:
          enabled &&
              (saved != null ||
                  (workshopEnabled && runnable && missing.isEmpty))
          ? (next) => _toggle(value, next)
          : null,
    );
  }
}

class _ChatPluginDeclaredSettings extends StatelessWidget {
  const _ChatPluginDeclaredSettings({
    super.key,
    required this.registry,
    required this.grants,
    required this.enabled,
  });

  final NyxPluginRuntimeRegistry registry;
  final List<ChatPluginGrant> grants;
  final bool enabled;

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: registry.changes,
    initialData: registry.revision,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final grant in grants)
          if (registry.contextFor(grant.id) case final host?)
            if (host.isCurrent &&
                host.release.digest == grant.digest &&
                host.settings.fields.isNotEmpty)
              Padding(
                key: ObjectKey(host.settings),
                padding: const EdgeInsets.only(bottom: 16),
                child: _ChatPluginSettingsCard(
                  key: ObjectKey(host.settings),
                  title: host.release.manifest.name,
                  settings: host.settings,
                  enabled: enabled,
                ),
              ),
      ],
    ),
  );
}

class _ChatPluginSettingsCard extends StatefulWidget {
  const _ChatPluginSettingsCard({
    super.key,
    required this.title,
    required this.settings,
    required this.enabled,
  });

  final String title;
  final NyxPluginSettings settings;
  final bool enabled;

  @override
  State<_ChatPluginSettingsCard> createState() =>
      _ChatPluginSettingsCardState();
}

class _ChatPluginSettingsCardState extends State<_ChatPluginSettingsCard> {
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
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              widget.title,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 16),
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
                return const Center(child: CircularProgressIndicator());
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
  );
}
