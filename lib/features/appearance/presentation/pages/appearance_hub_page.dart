// 组装外观设置首页，提供主题选择和各类外观配置入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../widgets/appearance_controls.dart';
import '../widgets/appearance_page_body.dart';
import '../widgets/appearance_preset_section.dart';

class AppearanceHubPage extends StatelessWidget {
  const AppearanceHubPage({
    super.key,
    required this.onSelectTheme,
    required this.onOpenCanvas,
    required this.onOpenBubbleLayout,
    required this.onOpenTypography,
    required this.onOpenCustomStyle,
  });

  final ValueChanged<NyxTheme> onSelectTheme;
  final VoidCallback onOpenCanvas;
  final VoidCallback onOpenBubbleLayout;
  final VoidCallback onOpenTypography;
  final VoidCallback onOpenCustomStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final modules = [
      ('画布与背景', '背景预设、暗化与模糊', onOpenCanvas),
      ('气泡与排版', '阅读模式、气泡圆角与网页卡片', onOpenBubbleLayout),
      ('字体与高亮', '正文字号、行高与高亮配色', onOpenTypography),
      ('自定义样式与脚本', '编辑草稿与查看内置预览', onOpenCustomStyle),
    ];
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: const Text('外观'),
        titleTextStyle: theme.textTheme.titleSmall,
        leadingWidth: 88,
        leading: Navigator.canPop(context)
            ? TextButton.icon(
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                label: const Text('返回'),
                style: TextButton.styleFrom(padding: const EdgeInsets.all(4)),
              )
            : null,
        actions: const [TextButton(onPressed: null, child: Text('导出'))],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: SafeArea(
        top: false,
        child: AppearancePageBody(
          children: [
            AppearancePresetSection(onSelect: onSelectTheme),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                const AppearanceSectionHeading('自定义'),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (index, (title, subtitle, onTap))
                          in modules.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        ListTile(
                          title: Text(title, style: theme.textTheme.titleSmall),
                          subtitle: Text(
                            subtitle,
                            style: theme.textTheme.bodySmall,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: onTap,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
