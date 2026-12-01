// L4 交互原语库：进度条、属性网格、徽章行、选择标签组、动作按钮、可折叠卡片与物品格网。
import 'dart:async';

import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/nyx_motion.dart';

const double _minTouch = 48;

/// 卡片配置可用的固定图标名；未知名称回落为 [fallback]。
IconData nyxPrimitiveIcon(
  String? name, {
  IconData fallback = Icons.bolt_outlined,
}) => switch (name) {
  'add' => Icons.add,
  'remove' => Icons.remove,
  'check' => Icons.check,
  'edit' => Icons.edit_outlined,
  'favorite' => Icons.favorite_border,
  'info' => Icons.info_outline,
  'star' => Icons.star_border,
  'shield' => Icons.shield_outlined,
  'heal' => Icons.healing_outlined,
  'bag' => Icons.backpack_outlined,
  'map' => Icons.map_outlined,
  'people' => Icons.groups_outlined,
  'flag' => Icons.flag_outlined,
  'refresh' => Icons.refresh,
  _ => fallback,
};

String _number(num value) =>
    value == value.roundToDouble() ? '${value.toInt()}' : value.toStringAsFixed(1);

/// 进度条 + 数值/上限标签；[max] 不大于 [min] 时只显示数值。
final class NyxStatBar extends StatelessWidget {
  const NyxStatBar({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    this.min = 0,
    this.dense = false,
  });

  final String label;
  final num? value;
  final num? max;
  final num min;

  /// 紧凑模式用于顶栏，标签与数值同行、进度条更细。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = value;
    final upper = max;
    final range = upper == null ? 0 : upper - min;
    final progress = current == null || range <= 0
        ? null
        : ((current - min) / range).clamp(0.0, 1.0).toDouble();
    final text = current == null
        ? '—'
        : upper == null
        ? _number(current)
        : '${_number(current)}/${_number(upper)}';
    return Semantics(
      role: progress == null ? null : SemanticsRole.progressBar,
      label: label,
      value: progress == null ? text : '$text，${(progress * 100).round()}%',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: dense ? theme.textTheme.labelSmall : theme.textTheme.labelMedium,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                text,
                style: (dense ? theme.textTheme.labelSmall : theme.textTheme.labelMedium)
                    ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          SizedBox(height: dense ? 2 : 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(dense ? 2 : 3),
            child: LinearProgressIndicator(
              value: progress ?? 0,
              minHeight: dense ? 4 : 6,
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条属性。
typedef NyxKeyValue = ({String label, String value});

/// 两列自适应属性网格；可用宽度不足 [twoColumnWidth] 时退为单列。
final class NyxKeyValueGrid extends StatelessWidget {
  const NyxKeyValueGrid({
    super.key,
    required this.entries,
    this.twoColumnWidth = 280,
  });

  final List<NyxKeyValue> entries;
  final double twoColumnWidth;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= twoColumnWidth ? 2 : 1;
        final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            for (final entry in entries)
              SizedBox(
                width: width,
                child: Semantics(
                  label: entry.label,
                  value: entry.value,
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.value,
                          textAlign: TextAlign.end,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 状态标签行。
final class NyxBadgeRow extends StatelessWidget {
  const NyxBadgeRow({super.key, required this.badges, this.label});

  final List<String> badges;

  /// 读屏时作为整行的前缀。
  final String? label;

  @override
  Widget build(BuildContext context) {
    if (badges.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: scheme.onSecondaryContainer,
    );
    return Semantics(
      label: label,
      value: badges.join('，'),
      excludeSemantics: true,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final badge in badges)
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(badge, style: style),
              ),
            ),
        ],
      ),
    );
  }
}

/// 选择标签组中的一项。
final class NyxChoiceOption<T> {
  const NyxChoiceOption({required this.value, required this.label, this.tooltip});
  final T value;
  final String label;
  final String? tooltip;
}

/// 单选/多选标签组；[onChanged] 为 null 时只读。
/// 单选模式再次点击已选项不会取消，除非 [allowEmpty] 为 true。
final class NyxChoiceChips<T> extends StatelessWidget {
  const NyxChoiceChips({
    super.key,
    required this.options,
    required this.selected,
    this.multiple = false,
    this.allowEmpty = false,
    this.maxSelected,
    this.label,
    this.onChanged,
  });

  final List<NyxChoiceOption<T>> options;
  final Set<T> selected;
  final bool multiple;
  final bool allowEmpty;
  final int? maxSelected;
  final String? label;
  final ValueChanged<Set<T>>? onChanged;

  void _tap(T value) {
    final changed = onChanged;
    if (changed == null) return;
    final next = {...selected};
    if (multiple) {
      if (!next.remove(value)) {
        if (maxSelected case final limit? when next.length >= limit) return;
        next.add(value);
      }
    } else if (next.contains(value)) {
      if (!allowEmpty) return;
      next.clear();
    } else {
      next
        ..clear()
        ..add(value);
    }
    changed(next);
  }

  @override
  Widget build(BuildContext context) {
    final full = multiple &&
        maxSelected != null &&
        selected.length >= maxSelected!;
    final chips = [
      for (final option in options)
        () {
          final isSelected = selected.contains(option.value);
          final enabled = onChanged != null && (isSelected || !full);
          final chip = multiple
              ? FilterChip(
                  label: Text(option.label),
                  selected: isSelected,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: enabled ? (_) => _tap(option.value) : null,
                )
              : ChoiceChip(
                  label: Text(option.label),
                  selected: isSelected,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: enabled ? (_) => _tap(option.value) : null,
                );
          return option.tooltip == null
              ? chip
              : Tooltip(message: option.tooltip!, child: chip);
        }(),
    ];
    return Semantics(
      container: true,
      label: label,
      child: Wrap(spacing: 8, runSpacing: 0, children: chips),
    );
  }
}

/// 触发变量变更或插件事件的动作按钮；执行期间自动禁用防止重复提交。
final class NyxActionButton extends StatefulWidget {
  const NyxActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.iconName,
    this.emphasis = false,
  });

  final String label;
  final FutureOr<void> Function()? onPressed;
  final String? iconName;

  /// true 使用实心按钮，用于确认等主操作。
  final bool emphasis;

  @override
  State<NyxActionButton> createState() => _NyxActionButtonState();
}

class _NyxActionButtonState extends State<NyxActionButton> {
  bool _running = false;

  Future<void> _run() async {
    final action = widget.onPressed;
    if (action == null || _running) return;
    setState(() => _running = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed == null || _running ? null : _run;
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(_minTouch, _minTouch)),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    final label = Text(widget.label);
    final Widget? icon = widget.iconName == null
        ? null
        : Icon(nyxPrimitiveIcon(widget.iconName), size: 18);
    final Widget button = switch ((widget.emphasis, icon)) {
      (true, final Widget i) => FilledButton.icon(
        style: style, onPressed: onPressed, icon: i, label: label),
      (true, null) => FilledButton(style: style, onPressed: onPressed, child: label),
      (false, final Widget i) => FilledButton.tonalIcon(
        style: style, onPressed: onPressed, icon: i, label: label),
      (false, null) => FilledButton.tonal(
        style: style, onPressed: onPressed, child: label),
    };
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: widget.label,
      excludeSemantics: true,
      child: button,
    );
  }
}

/// 可折叠详情卡片；展开动画在系统减弱动效时归零。
final class NyxCollapsibleCard extends StatefulWidget {
  const NyxCollapsibleCard({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.leading,
    this.initiallyExpanded = true,
    this.onExpansionChanged,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget child;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  State<NyxCollapsibleCard> createState() => _NyxCollapsibleCardState();
}

class _NyxCollapsibleCardState extends State<NyxCollapsibleCard> {
  late bool _expanded = widget.initiallyExpanded;

  void _toggle() {
    setState(() => _expanded = !_expanded);
    widget.onExpansionChanged?.call(_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final duration = NyxMotion.duration(context, NyxMotion.medium);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: widget.title,
            hint: widget.subtitle,
            excludeSemantics: true,
            child: InkWell(
              onTap: _toggle,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _minTouch),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
                  child: Row(
                    children: [
                      if (widget.leading case final leading?) ...[
                        leading,
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.title, style: theme.textTheme.titleSmall),
                            if (widget.subtitle case final subtitle?)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: duration,
                        curve: NyxMotion.curve,
                        child: const SizedBox.square(
                          dimension: _minTouch,
                          child: Icon(Icons.expand_more),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: NyxMotion.curve,
            alignment: AlignmentDirectional.topStart,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: widget.child,
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// 背包格中的一件物品。
final class NyxInventoryItem {
  const NyxInventoryItem({
    required this.name,
    this.count = 1,
    this.description,
    this.iconName,
  });
  final String name;
  final int count;
  final String? description;
  final String? iconName;
}

/// 背包/物品格网：数量大于 1 时显示徽标；点击默认弹出详情底板。
final class NyxInventoryGrid extends StatelessWidget {
  const NyxInventoryGrid({
    super.key,
    required this.items,
    this.onItemTap,
    this.emptyLabel = '空',
    this.tileExtent = 72,
  });

  final List<NyxInventoryItem> items;
  final ValueChanged<NyxInventoryItem>? onItemTap;
  final String emptyLabel;
  final double tileExtent;

  void _showDetails(BuildContext context, NyxInventoryItem item) {
    final callback = onItemTap;
    if (callback != null) {
      callback(item);
      return;
    }
    unawaited(showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) {
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text('数量 ${item.count}', style: theme.textTheme.labelMedium),
              if (item.description case final description?) ...[
                const SizedBox(height: 12),
                Text(description, style: theme.textTheme.bodyMedium),
              ],
            ],
          ),
        );
      },
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (items.isEmpty) {
      return Text(
        emptyLabel,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          Semantics(
            button: true,
            label: item.name,
            value: '数量 ${item.count}',
            hint: '查看详情',
            excludeSemantics: true,
            child: SizedBox.square(
              dimension: tileExtent,
              child: Material(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _showDetails(context, item),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Badge(
                          isLabelVisible: item.count > 1,
                          label: Text(item.count > 999 ? '999+' : '${item.count}'),
                          child: Icon(
                            nyxPrimitiveIcon(item.iconName, fallback: Icons.inventory_2_outlined),
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
