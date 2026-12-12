// 组装工坊共享配置与资源入口并在行尾显示当前值，备份与设置只在已装配时开放。
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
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
    String? count(int? n, String unit) =>
        n == null || n == 0 ? null : '$n $unit';
    final modules = <StudioModuleTile>[
      if (widget.onOpenAppearance case final open?)
        StudioModuleTile(
          title: '默认外观',
          icon: NyxIcons.appearance,
          group: '外观与人设',
          onTap: open,
        ),
      StudioModuleTile(
        title: '人设',
        value: values?.personaLabel,
        icon: NyxIcons.personas,
        group: '外观与人设',
        onTap: widget.onOpenPersonas,
      ),
      StudioModuleTile(
        title: '世界书',
        value: count(values?.worldbookCount, '本'),
        icon: NyxIcons.worldbook,
        group: '创作资产',
        onTap: widget.onOpenLorebooks,
      ),
      StudioModuleTile(
        title: '预设',
        value: values?.presetLabel,
        icon: NyxIcons.presets,
        group: '创作资产',
        onTap: widget.onOpenPresets,
      ),
      StudioModuleTile(
        title: '正则',
        value: count(values?.regexCount, '条'),
        icon: NyxIcons.regex,
        group: '创作资产',
        onTap: widget.onOpenRegex,
      ),
      if (widget.onOpenQuickPhrases case final open?)
        StudioModuleTile(
          title: '快捷短语',
          value: count(values?.quickPhraseCount, '条'),
          icon: NyxIcons.quickPhrases,
          group: '创作资产',
          onTap: open,
        ),
      if (widget.onOpenResourceBackup case final open?)
        StudioModuleTile(
          title: '资源备份',
          icon: NyxIcons.backup,
          group: '创作资产',
          onTap: open,
        ),
      if (widget.onOpenMemory case final open?)
        StudioModuleTile(
          title: '长期记忆',
          icon: NyxIcons.memory,
          group: '扩展',
          onTap: open,
        ),
      if (widget.onOpenImageGeneration case final open?)
        StudioModuleTile(
          title: '图像生成',
          icon: Icons.image_outlined,
          group: '扩展',
          onTap: open,
        ),
      StudioModuleTile(
        title: '插件',
        value: count(values?.enabledPluginCount, '个已启用'),
        icon: NyxIcons.plugins,
        group: '扩展',
        onTap: widget.onOpenPlugins,
      ),
    ];

    final page = NyxPageScaffold(
      title: '工坊',
      actions: [
        NyxAppBarPrimaryAction(
          icon: NyxIcons.addAction,
          label: '导入',
          onPressed: widget.onImport,
        ),
        if (widget.onOpenSettings case final open?)
          IconButton(
            tooltip: '设置',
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
