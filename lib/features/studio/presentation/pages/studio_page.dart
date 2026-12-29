// 组装工坊共享配置与资源入口并在行尾显示当前值，备份与设置只在已装配时开放。
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';

import '../view_models/studio_summary_view_model.dart';
import '../widgets/studio_model_summary.dart';
import '../widgets/studio_module_navigation.dart';
import '../widgets/studio_module_tile.dart';

/// Studio entry page. All destinations are supplied by the app as callbacks.
class StudioPage extends StatefulWidget {
  const StudioPage({
    super.key,
    required this.onImport,
    required this.onOpenModelSettings,
    required this.onOpenLorebooks,
    required this.onOpenPresets,
    required this.onOpenRegex,
    required this.onOpenPlugins,
    this.onOpenQuickPhrases,
    required this.onOpenPersonas,
    this.onOpenAppearance,
    this.onOpenMemory,
    this.onOpenImageGeneration,
    this.onOpenResourceBackup,
    this.onOpenSettings,
    this.modelRepository,
    this.personaRepository,
    this.resourceRepository,
    this.pluginRepository,
  });

  final VoidCallback onImport;
  final VoidCallback onOpenModelSettings;
  final VoidCallback onOpenLorebooks;
  final VoidCallback onOpenPresets;
  final VoidCallback onOpenRegex;
  final VoidCallback onOpenPlugins;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback onOpenPersonas;
  final VoidCallback? onOpenAppearance;
  final VoidCallback? onOpenMemory;
  final VoidCallback? onOpenImageGeneration;
  final VoidCallback? onOpenResourceBackup;
  final VoidCallback? onOpenSettings;

  /// 行尾当前值来源；均为空时各行只显示标题。
  final ModelConnectionRepository? modelRepository;
  final PersonaRepository? personaRepository;
  final ResourceCatalogRepository? resourceRepository;
  final PluginInstallationRepository? pluginRepository;

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  Animation<double>? _secondary;
  StudioSummaryViewModel? _summary;

  @override
  void initState() {
    super.initState();
    if (widget.modelRepository != null ||
        widget.personaRepository != null ||
        widget.resourceRepository != null ||
        widget.pluginRepository != null) {
      _summary = StudioSummaryViewModel(
        models: widget.modelRepository,
        personas: widget.personaRepository,
        resources: widget.resourceRepository,
        plugins: widget.pluginRepository,
      )..load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 从二级页面返回时刷新当前值。
    final animation = ModalRoute.of(context)?.secondaryAnimation;
    if (animation == _secondary) return;
    _secondary?.removeStatusListener(_onSecondary);
    _secondary = animation?..addStatusListener(_onSecondary);
  }

  void _onSecondary(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) _summary?.load();
  }

  @override
  void dispose() {
    _secondary?.removeStatusListener(_onSecondary);
    _summary?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    if (summary == null) return _build(context, null);
    return ListenableBuilder(
      listenable: summary,
      builder: (context, _) => _build(context, summary.value),
    );
  }

  Widget _build(BuildContext context, StudioSummary? values) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    String? count(int? n, String zhUnit, String enUnit) =>
        n == null ? null : (n == 0 ? s.text('暂无', 'None') : '$n ${s.text(zhUnit, enUnit)}');
    final modules = <StudioModuleTile>[
      if (widget.onOpenAppearance case final open?)
        StudioModuleTile(
          title: s.workshopDefaultAppearance,
          value: nyx.name,
          icon: NyxIcons.appearance,
          group: s.workshopAppearanceAndPersona,
          onTap: open,
        ),
      StudioModuleTile(
        title: s.chatPersona,
        value: values?.personaLabel,
        icon: NyxIcons.personas,
        group: s.workshopAppearanceAndPersona,
        onTap: widget.onOpenPersonas,
      ),
      StudioModuleTile(
        title: s.chatWorldbook,
        value: count(values?.worldbookCount, '本', 'books'),
        icon: NyxIcons.worldbook,
        group: s.workshopAssets,
        onTap: widget.onOpenLorebooks,
      ),
      StudioModuleTile(
        title: s.chatPreset,
        value: values?.presetLabel,
        icon: NyxIcons.presets,
        group: s.workshopAssets,
        onTap: widget.onOpenPresets,
      ),
      StudioModuleTile(
        title: s.chatRegex,
        value: count(values?.regexCount, '条', 'rules'),
        icon: NyxIcons.regex,
        group: s.workshopAssets,
        onTap: widget.onOpenRegex,
      ),
      if (widget.onOpenQuickPhrases case final open?)
        StudioModuleTile(
          title: s.chatQuickPhrases,
          value: count(values?.quickPhraseCount, '条', 'items'),
          icon: NyxIcons.quickPhrases,
          group: s.workshopAssets,
          onTap: open,
        ),
      if (widget.onOpenResourceBackup case final open?)
        StudioModuleTile(
          title: s.workshopResourceBackup,
          value: s.text('仅含创作资产，不含角色与对话', 'Assets only, excludes chats'),
          icon: NyxIcons.backup,
          group: s.workshopAssets,
          onTap: open,
        ),
      if (widget.onOpenMemory case final open?)
        StudioModuleTile(
          title: s.chatMemory,
          value: s.text('默认策略', 'Defaults'),
          icon: NyxIcons.memory,
          group: s.workshopExtensions,
          onTap: open,
        ),
      if (widget.onOpenImageGeneration case final open?)
        StudioModuleTile(
          title: s.workshopImageGen,
          value: s.text('模型与工作流', 'Providers & flows'),
          icon: Icons.image_outlined,
          group: s.workshopExtensions,
          onTap: open,
        ),
      StudioModuleTile(
        title: s.workshopPlugins,
        value: count(values?.enabledPluginCount, '个已启用', 'enabled'),
        icon: NyxIcons.plugins,
        group: s.workshopExtensions,
        onTap: widget.onOpenPlugins,
      ),
    ];

    final page = NyxPageScaffold(
      title: s.workshopTitle,
      actions: [
        NyxAppBarPrimaryAction(
          icon: NyxIcons.addAction,
          label: s.importLabel,
          onPressed: widget.onImport,
        ),
        if (widget.onOpenSettings case final open?)
          IconButton(
            tooltip: s.settingsTitle,
            onPressed: open,
            icon: const Icon(NyxIcons.settings),
          ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          StudioModelSummary(
            onOpenModelSettings: widget.onOpenModelSettings,
            configured: values?.modelConfigured,
            modelLabel: values?.modelLabel,
          ),
          const SizedBox(height: 24),
          StudioModuleNavigation(modules: modules),
        ],
      ),
    );
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    if (animation == null) return page;
    // 工坊入场完成后才接收下一次点击，避免快速连点落到同位置的模块。
    return AnimatedBuilder(
      animation: animation,
      child: page,
      builder: (context, child) => IgnorePointer(
        ignoring: !animation.isCompleted || route?.isCurrent == false,
        child: child,
      ),
    );
  }
}
