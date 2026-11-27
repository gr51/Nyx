// 组装工坊共享配置与资源入口，备份只在真实能力已装配时开放。
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/studio_model_summary.dart';
import '../widgets/studio_module_navigation.dart';
import '../widgets/studio_module_tile.dart';

/// Studio entry page. All destinations are supplied by the app as callbacks.
class StudioPage extends StatelessWidget {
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
    required this.onOpenLocalAssets,
    this.onOpenAppearance,
    this.onOpenMemory,
    this.onOpenResourceBackup,
    this.onOpenCompatRuntime,
    this.onOpenCompatibilityMatrix,
  });

  final VoidCallback onImport;
  final VoidCallback onOpenModelSettings;
  final VoidCallback onOpenLorebooks;
  final VoidCallback onOpenPresets;
  final VoidCallback onOpenRegex;
  final VoidCallback onOpenPlugins;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback onOpenPersonas;
  final VoidCallback onOpenLocalAssets;
  final VoidCallback? onOpenAppearance;
  final VoidCallback? onOpenMemory;
  final VoidCallback? onOpenResourceBackup;
  final VoidCallback? onOpenCompatRuntime;
  final VoidCallback? onOpenCompatibilityMatrix;

  @override
  Widget build(BuildContext context) {
    final modules = <StudioModuleTile>[
      if (onOpenAppearance case final open?)
        StudioModuleTile(
          title: '默认外观',
          subtitle: '主题、排版与字号',
          icon: Icons.palette_outlined,
          group: '外观与人设',
          onTap: open,
        ),
      StudioModuleTile(
        title: '人设',
        icon: Icons.face_outlined,
        group: '外观与人设',
        onTap: onOpenPersonas,
      ),
      StudioModuleTile(
        title: '世界书',
        subtitle: '词条与触发关键词',
        icon: Icons.menu_book_outlined,
        group: '创作资产',
        onTap: onOpenLorebooks,
      ),
      StudioModuleTile(
        title: '预设',
        subtitle: '系统指令与全局默认',
        icon: Icons.auto_fix_high_outlined,
        group: '创作资产',
        onTap: onOpenPresets,
      ),
      StudioModuleTile(
        title: '正则',
        subtitle: '消息替换规则',
        icon: Icons.find_replace_rounded,
        group: '创作资产',
        onTap: onOpenRegex,
      ),
      if (onOpenQuickPhrases case final open?)
        StudioModuleTile(
          title: '快捷短语',
          icon: Icons.bolt_outlined,
          group: '创作资产',
          onTap: open,
        ),
      if (onOpenMemory case final open?)
        StudioModuleTile(
          title: '长期记忆',
          subtitle: '记忆注入策略与摘要模板',
          icon: Icons.psychology_outlined,
          group: '扩展与运维',
          onTap: open,
        ),
      StudioModuleTile(
        title: '插件',
        icon: Icons.extension_outlined,
        group: '扩展与运维',
        onTap: onOpenPlugins,
      ),
      if (onOpenCompatRuntime case final open?)
        StudioModuleTile(
          title: 'ST 兼容运行时',
          subtitle: '酒馆前端、JSR 与按需兼容包',
          icon: Icons.public_rounded,
          group: '扩展与运维',
          onTap: open,
        ),
      if (onOpenCompatibilityMatrix case final open?)
        StudioModuleTile(
          title: '兼容矩阵与许可',
          subtitle: '已验证组合与第三方许可清单',
          icon: Icons.verified_outlined,
          group: '扩展与运维',
          onTap: open,
        ),
      StudioModuleTile(
        title: '本地资源管理器',
        icon: Icons.folder_open_outlined,
        group: '扩展与运维',
        onTap: onOpenLocalAssets,
      ),
      if (onOpenResourceBackup case final open?)
        StudioModuleTile(
          title: '资源备份',
          subtitle: '世界书、预设、正则与快捷短语',
          icon: Icons.cloud_sync_outlined,
          group: '扩展与运维',
          onTap: open,
        ),
    ];

    return NyxPageScaffold(
      title: '工坊',
      actions: [TextButton(onPressed: onImport, child: const Text('+ 导入'))],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          StudioModelSummary(onOpenModelSettings: onOpenModelSettings),
          const SizedBox(height: 24),
          StudioModuleNavigation(modules: modules),
        ],
      ),
    );
  }
}
