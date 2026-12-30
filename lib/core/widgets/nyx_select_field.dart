// 提供统一的现代底部弹窗选择器与紧凑胶囊触发器，替代默认下拉框并支持空值、副标题与校验提示。
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

/// 单个可选项。
final class NyxSelectOption<T> {
  const NyxSelectOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.enabled = true,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final bool enabled;
}

/// 弹出统一样式的底部单选列表并返回选中值；取消返回 null。
Future<T?> showNyxSelectSheet<T>({
  required BuildContext context,
  required String? title,
  required List<NyxSelectOption<T>> options,
  T? selected,
}) async {
  if (options.isEmpty) return null;
  HapticFeedback.selectionClick();
  final index = await _showNyxSelectIndexSheet<T?>(
    context: context,
    title: title,
    options: [
      for (final option in options)
        NyxSelectOption<T?>(
          value: option.value,
          label: option.label,
          subtitle: option.subtitle,
          icon: option.icon,
          enabled: option.enabled,
        ),
    ],
    selected: selected,
  );
  if (index == null || index < 0 || index >= options.length) return null;
  return options[index].value;
}

/// 弹出统一样式的底部选择列表；返回选中的索引（避免 T 为可空类型时无法区分取消与选空）。
Future<int?> _showNyxSelectIndexSheet<T>({
  required BuildContext context,
  required String? title,
  required List<NyxSelectOption<T>> options,
  required T selected,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final theme = Theme.of(context);
  final tokens = NyxSurfaceTokens.of(theme);
  return showModalBottomSheet<int>(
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
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null && title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: tokens.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  itemCount: options.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final option = options[index];
                    final isSelected = option.value == selected;
                    final canPick = option.enabled;
                    return Material(
                      color: isSelected
                          ? tokens.accent.withValues(alpha: 0.09)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: canPick
                            ? () {
                                HapticFeedback.selectionClick();
                                Navigator.of(sheetContext).pop(index);
                              }
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              if (option.icon case final icon?) ...[
                                Icon(
                                  icon,
                                  size: 18,
                                  color: !canPick
                                      ? tokens.muted.withValues(alpha: 0.4)
                                      : isSelected
                                      ? tokens.accent
                                      : tokens.muted,
                                ),
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      option.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: !canPick
                                                ? tokens.muted.withValues(
                                                    alpha: 0.45,
                                                  )
                                                : isSelected
                                                ? tokens.accent
                                                : tokens.text,
                                            fontWeight: isSelected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                    ),
                                    if (option.subtitle case final sub?
                                        when sub.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        sub,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: tokens.muted),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 10),
                                Icon(
                                  NyxIcons.check,
                                  size: 18,
                                  color: tokens.accent,
                                ),
                              ],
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
}

/// 现代圆角表单选择器：点击弹出底部列表，避免默认下拉菜单的突兀弹出框样式。
class NyxSelectField<T> extends StatelessWidget {
  const NyxSelectField({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.sheetTitle,
    this.hintText,
    this.helperText,
    this.errorText,
    this.enabled = true,
    this.dense = false,
  });

  final T value;
  final List<NyxSelectOption<T>> options;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String? sheetTitle;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final bool dense;

  NyxSelectOption<T>? get _selected {
    for (final option in options) {
      if (option.value == value) return option;
    }
    return null;
  }

  Future<void> _openSheet(BuildContext context) async {
    if (!enabled || onChanged == null || options.isEmpty) return;
    HapticFeedback.selectionClick();
    final pickedIndex = await _showNyxSelectIndexSheet<T>(
      context: context,
      title: sheetTitle ?? label,
      options: options,
      selected: value,
    );
    if (pickedIndex != null &&
        pickedIndex >= 0 &&
        pickedIndex < options.length) {
      onChanged?.call(options[pickedIndex].value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = NyxSurfaceTokens.of(theme);
    final selected = _selected;
    final interactive = enabled && onChanged != null && options.isNotEmpty;
    final hasError = errorText != null && errorText!.isNotEmpty;
    final resolvedHint =
        hintText ?? NyxStrings.tr(context, '请选择', 'Please select');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label case final text? when text.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              text,
              style: theme.textTheme.labelMedium?.copyWith(
                color: hasError ? colors.error : tokens.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
        Semantics(
          button: true,
          enabled: interactive,
          label: label == null
              ? selected?.label ?? resolvedHint
              : '$label，${selected?.label ?? resolvedHint}',
          child: Material(
            color: interactive
                ? tokens.surface
                : tokens.surfaceAlt.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: interactive ? () => _openSheet(context) : null,
              child: Container(
                constraints: BoxConstraints(minHeight: dense ? 40 : 44),
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: dense ? 8 : 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: hasError
                        ? colors.error
                        : tokens.border.withValues(
                            alpha: interactive ? 0.78 : 0.45,
                          ),
                    width: hasError ? 1.2 : 0.8,
                  ),
                ),
                child: Row(
                  children: [
                    if (selected?.icon case final icon?) ...[
                      Icon(
                        icon,
                        size: 17,
                        color: interactive
                            ? tokens.muted
                            : tokens.muted.withValues(alpha: 0.5),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        selected?.label ?? resolvedHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: selected == null
                              ? tokens.muted
                              : interactive
                              ? tokens.text
                              : tokens.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      NyxIcons.selectChevron,
                      size: 18,
                      color: interactive
                          ? tokens.muted
                          : tokens.muted.withValues(alpha: 0.45),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 6),
            child: Text(
              errorText!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          )
        else if (helperText case final help? when help.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 6),
            child: Text(
              help,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
          ),
      ],
    );
  }
}

/// 紧凑胶囊选择器：用于筛选栏/排序栏，点击弹出统一样式的底部选择抽屉。
class NyxSelectPill<T> extends StatelessWidget {
  const NyxSelectPill({
    super.key,
    required this.title,
    required this.label,
    required this.selected,
    required this.options,
    required this.onChanged,
    this.active = false,
    this.leadingIcon,
    this.maxWidth = 200,
  });

  final String title;
  final String label;
  final T selected;
  final List<NyxSelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final bool active;
  final IconData? leadingIcon;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    return Material(
      color: active ? tokens.accent.withValues(alpha: 0.1) : tokens.surface,
      shape: StadiumBorder(
        side: BorderSide(
          color: active
              ? tokens.accent.withValues(alpha: 0.4)
              : tokens.border.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () async {
          HapticFeedback.selectionClick();
          final pickedIndex = await _showNyxSelectIndexSheet<T>(
            context: context,
            title: title,
            options: options,
            selected: selected,
          );
          if (pickedIndex != null &&
              pickedIndex >= 0 &&
              pickedIndex < options.length) {
            final next = options[pickedIndex].value;
            if (next != selected) {
              onChanged(next);
            }
          }
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: 38, maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingIcon case final icon?) ...[
                  Icon(
                    icon,
                    size: 15,
                    color: active ? tokens.accent : tokens.muted,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? tokens.accent : tokens.text,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  NyxIcons.selectChevron,
                  size: 15,
                  color: active ? tokens.accent : tokens.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
