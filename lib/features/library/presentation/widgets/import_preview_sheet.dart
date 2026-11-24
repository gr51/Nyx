// 提供角色库导入预览弹层内容，并处理滚动、键盘与底部安全区。
import 'package:material_ui/material_ui.dart';

/// Preview-only content for the library's modal import sheet.
///
/// The modal route supplies its drag handle and top safe area. This content
/// handles the bottom safe area, keyboard inset, and scrolling independently.
class ImportPreviewSheet extends StatelessWidget {
  const ImportPreviewSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondaryStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
      height: 1.65,
    );

    // The route already animates the sheet; do not add a second content reveal.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth < 360 ? 20.0 : 28.0;

            return SingleChildScrollView(
              primary: false,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                0,
                horizontalPadding,
                24,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 504),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              header: true,
                              child: Text(
                                '角色卡导入说明',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          IconButton(
                            tooltip: '关闭导入预览',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor: colors.onSurfaceVariant,
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close_rounded, size: 22),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '首屏预览，文件导入下一步接入',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.6,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Divider(color: colors.outlineVariant, height: 1),
                      const SizedBox(height: 24),
                      Text(
                        '计划支持的格式',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('PNG 角色卡、JSON、CHARX', style: secondaryStyle),
                      const SizedBox(height: 12),
                      Text('文件选择、解析与保存尚未接入，本次预览不会创建角色。', style: secondaryStyle),
                      const SizedBox(height: 28),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 14,
                            ),
                            visualDensity: VisualDensity.standard,
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('知道了', textAlign: TextAlign.center),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
