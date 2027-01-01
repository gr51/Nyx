// 提供统一的现代底部操作面板，替代原始 PopupMenuButton 下拉菜单，支持图标、副标题、禁用态与危险操作着色。
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

/// 底部操作面板中的单个操作项。
final class NyxSheetAction<T> {
  const NyxSheetAction({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.enabled = true,
    this.destructive = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final bool enabled;
  final bool destructive;
}

/// 弹出统一样式的底部操作面板并返回用户选择的操作值；取消返回 null。
Future<T?> showNyxActionSheet<T>({
  required BuildContext context,
  String? title,
  String? subtitle,
  required List<NyxSheetAction<T>> actions,
}) async {
  if (actions.isEmpty) return null;
  FocusManager.instance.primaryFocus?.unfocus();
  HapticFeedback.selectionClick();
  final theme = Theme.of(context);
  final tokens = NyxSurfaceTokens.of(theme);
  final errorColor = theme.colorScheme.error;

  final index = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: tokens.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetContext) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.62;
      final hasHeader =
          (title != null && title.isNotEmpty) ||
          (subtitle != null && subtitle.isNotEmpty);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasHeader)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title != null && title.isNotEmpty)
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: tokens.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: actions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final action = actions[index];
                    final canTap = action.enabled;
                    final fgColor = !canTap
                        ? tokens.muted.withValues(alpha: 0.42)
                        : action.destructive
                        ? errorColor
                        : tokens.text;
                    final iconColor = !canTap
                        ? tokens.muted.withValues(alpha: 0.38)
                        : action.destructive
                        ? errorColor
                        : tokens.muted;
                    return Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: canTap
                            ? () {
                                HapticFeedback.selectionClick();
                                Navigator.of(sheetContext).pop(index);
                              }
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          child: Row(
                            children: [
                              if (action.icon case final icon?) ...[
                                Icon(icon, size: 20, color: iconColor),
                                const SizedBox(width: 14),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      action.label,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: fgColor,
                                            fontWeight: FontWeight.w500,
                                          ),
                                    ),
                                    if (action.subtitle case final sub?
                                        when sub.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        sub,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: tokens.muted),
                                      ),
                                    ],
                                  ],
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
            ],
          ),
        ),
      );
    },
  );
  if (index == null || index < 0 || index >= actions.length) return null;
  return actions[index].value;
}
