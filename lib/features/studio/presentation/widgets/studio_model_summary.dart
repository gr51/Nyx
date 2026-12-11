// 提供模型、路由与供应商管理入口，以工坊主卡展示当前模型连接状态；窄屏大字号时将管理动作移到状态下方。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

/// Navigation to model management with the current model as hero card.
class StudioModelSummary extends StatelessWidget {
  const StudioModelSummary({
    super.key,
    required this.onOpenModelSettings,
    this.configured,
    this.modelLabel,
  });

  final VoidCallback onOpenModelSettings;

  /// 为空表示尚未读取，不显示状态值。
  final bool? configured;
  final String? modelLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final needsSetup = configured == false;
    final isReady = configured == true && (modelLabel?.isNotEmpty ?? false);
    final statusText = needsSetup
        ? '未配置模型连接'
        : isReady
        ? modelLabel!
        : '点击管理模型与路由';
    final isDark = theme.brightness == Brightness.dark;
    final action = Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: needsSetup ? nyx.accent : nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: needsSetup
            ? null
            : Border.all(
                color: nyx.border.withValues(alpha: isDark ? 0.65 : 0.6),
                width: 0.6,
              ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(
            needsSetup ? '去配置' : '管理',
            style: theme.textTheme.labelSmall?.copyWith(
              color: needsSetup ? nyx.accentText : nyx.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: needsSetup ? nyx.accentText : nyx.muted,
          ),
        ],
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: nyx.text.withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: Material(
        color: needsSetup ? nyx.accent.withValues(alpha: 0.08) : nyx.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('studio-model'),
          onTap: onOpenModelSettings,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: needsSetup
                    ? nyx.accent.withValues(alpha: 0.35)
                    : nyx.border.withValues(alpha: isDark ? 0.65 : 0.6),
                width: 0.75,
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final scaler = MediaQuery.textScalerOf(context);
                final titleWidth =
                    4 * scaler.scale(theme.textTheme.titleSmall?.fontSize ?? 15) +
                    15;
                final actionWidth =
                    3 * scaler.scale(theme.textTheme.labelSmall?.fontSize ?? 11) +
                    38;
                final compact =
                    constraints.maxWidth < 44 + 28 + titleWidth + actionWidth;
                return Row(
                  crossAxisAlignment: compact
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  spacing: 13,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: needsSetup
                            ? nyx.accent.withValues(alpha: 0.14)
                            : nyx.surfaceAlt,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: needsSetup
                              ? nyx.accent.withValues(alpha: 0.28)
                              : nyx.border.withValues(alpha: 0.45),
                          width: 0.6,
                        ),
                      ),
                      child: Icon(
                        Icons.memory_rounded,
                        size: 20,
                        color: needsSetup ? nyx.accent : nyx.text,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 3,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 7,
                            children: [
                              Flexible(
                                child: Text(
                                  '模型配置',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (configured != null)
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: needsSetup
                                        ? nyx.accent
                                        : NyxBasePalette.successFor(
                                            nyx.brightness,
                                          ),
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: needsSetup ? nyx.accent : nyx.muted,
                              fontWeight: needsSetup ? FontWeight.w600 : null,
                            ),
                          ),
                          if (compact)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: action,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!compact) action,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
