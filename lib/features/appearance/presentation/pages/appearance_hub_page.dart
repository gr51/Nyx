// 组装外观设置首页，提供主题选择和各类外观配置入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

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
    this.onOpenLocalAssets,
    this.onOpenTokenExchange,
  });

  final ValueChanged<NyxTheme> onSelectTheme;
  final VoidCallback onOpenCanvas;
  final VoidCallback onOpenBubbleLayout;
  final VoidCallback onOpenTypography;
  final VoidCallback onOpenCustomStyle;
  final VoidCallback? onOpenLocalAssets;
  final VoidCallback? onOpenTokenExchange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final modules = [
      ('画布与背景', '背景图、暗化与模糊', onOpenCanvas),
      if (onOpenLocalAssets case final open?)
        ('本地背景图库', '导入与管理背景图片', open),
      ('气泡与排版', '阅读模式、气泡样式与输入区', onOpenBubbleLayout),
      ('字体与高亮', '正文字号、行高与高亮配色', onOpenTypography),
      ('自定义气泡样式', '实时预览与设置默认样式', onOpenCustomStyle),
      if (onOpenTokenExchange != null)
        ('外观备份', '导入与导出外观配置', onOpenTokenExchange!),
    ];
    return NyxPageScaffold(
      title: '外观',
      body: AppearancePageBody(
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
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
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
    );
  }
}
