// 增强状态栏面板：把声明式节点树映射为七种交互原语，顶栏紧凑条与可折叠完整面板两种形态。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/status_hud_config.dart';
import '../../domain/services/native_card_json.dart';
import '../../domain/services/status_hud_controller.dart';
import 'native_card_runtime_builder.dart';
import 'nyx_interactive_primitives.dart';

/// 顶栏紧凑状态条。
final class StatusHudCompactBar extends StatelessWidget {
  const StatusHudCompactBar({super.key, required this.controller});

  final StatusHudController controller;

  @override
  Widget build(BuildContext context) => NativeCardRuntimeBuilder<StatusHudConfig>(
    runtime: controller,
    builder: (context, config) {
      if (config.compact.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          for (final item in config.compact)
            SizedBox(
              width: 120,
              child: NyxStatBar(
                dense: true,
                label: item.label,
                value: controller.number(item.key),
                max: controller.number(item.maxKey) ?? item.max,
                min: item.min,
              ),
            ),
        ],
      );
    },
  );
}

/// 完整状态面板。
final class StatusHudPanel extends StatelessWidget {
  const StatusHudPanel({super.key, required this.controller});

  final StatusHudController controller;

  @override
  Widget build(BuildContext context) => NativeCardRuntimeBuilder<StatusHudConfig>(
    runtime: controller,
    builder: (context, config) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final node in config.nodes) StatusHudNodeView(controller: controller, node: node),
      ],
    ),
  );
}

/// 单个声明式节点。
final class StatusHudNodeView extends StatelessWidget {
  const StatusHudNodeView({super.key, required this.controller, required this.node});

  final StatusHudController controller;
  final StatusHudNode node;

  @override
  Widget build(BuildContext context) {
    final content = _content(context);
    if (content == null) return const SizedBox.shrink();
    final label = node.label;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: label == null
          ? content
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(label, style: Theme.of(context).textTheme.titleSmall),
                ),
                const SizedBox(height: 4),
                content,
              ],
            ),
    );
  }

  Widget? _content(BuildContext context) {
    switch (node.kind) {
      case StatusHudNodeKind.statBar:
        return NyxStatBar(
          label: node.label ?? '',
          value: controller.number(node.key),
          max: controller.upperBound(node),
          min: node.min,
        );
      case StatusHudNodeKind.keyValueGrid:
        return NyxKeyValueGrid(
          entries: [
            for (final field in node.fields)
              (label: field.label, value: displayValue(controller.value(field.key!))),
          ],
        );
      case StatusHudNodeKind.badgeRow:
        final badges = controller.badges(node);
        return badges.isEmpty ? null : NyxBadgeRow(label: node.label, badges: badges);
      case StatusHudNodeKind.choiceChips:
        return NyxChoiceChips<Object>(
          label: node.label,
          multiple: node.multiple,
          allowEmpty: !node.multiple,
          selected: controller.selectedChoices(node),
          options: [
            for (final choice in node.choices)
              NyxChoiceOption(value: choice.value, label: choice.label),
          ],
          onChanged: (values) => runNativeCardAction(() => controller.choose(node, values)),
        );
      case StatusHudNodeKind.actionButton:
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: NyxActionButton(
            label: node.label ?? '',
            iconName: node.iconName,
            onPressed: () => runNativeCardAction(() => controller.runAction(node)),
          ),
        );
      case StatusHudNodeKind.collapsible:
        return NyxCollapsibleCard(
          title: node.label ?? '',
          initiallyExpanded: node.initiallyExpanded,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final child in node.children)
                StatusHudNodeView(controller: controller, node: child),
            ],
          ),
        );
      case StatusHudNodeKind.inventoryGrid:
        return NyxInventoryGrid(
          items: [
            for (final item in controller.inventory(node))
              NyxInventoryItem(
                name: item.name,
                count: item.count,
                description: item.description,
                iconName: item.icon,
              ),
          ],
        );
    }
  }
}
