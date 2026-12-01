// 角色/团队编队面板：按定位与标签筛选角色池，加入或移出在场队员。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/roster_selector_config.dart';
import '../../domain/services/roster_selector_controller.dart';
import 'native_card_runtime_builder.dart';
import 'nyx_interactive_primitives.dart';

final class RosterSelectorPanel extends StatefulWidget {
  const RosterSelectorPanel({super.key, required this.controller});

  final RosterSelectorController controller;

  @override
  State<RosterSelectorPanel> createState() => _RosterSelectorPanelState();
}

class _RosterSelectorPanelState extends State<RosterSelectorPanel> {
  Set<String> _filter = const {};

  @override
  Widget build(BuildContext context) => NativeCardRuntimeBuilder<RosterSelectorConfig>(
    runtime: widget.controller,
    builder: (context, config) {
      final controller = widget.controller;
      final theme = Theme.of(context);
      final tags = config.filterTags;
      final visible = [
        for (final member in config.pool)
          if (_filter.isEmpty ||
              _filter.contains(member.role) ||
              member.tags.any(_filter.contains))
            member,
      ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(config.title, style: theme.textTheme.titleMedium),
                ),
              ),
              Text(
                '${controller.party.length}/${config.maxActive}',
                semanticsLabel: '在场 ${controller.party.length} 人，上限 ${config.maxActive} 人',
                style: theme.textTheme.labelLarge,
              ),
            ],
          ),
          if (tags.length > 1) ...[
            const SizedBox(height: 4),
            NyxChoiceChips<String>(
              label: '筛选',
              multiple: true,
              selected: _filter,
              options: [for (final tag in tags) NyxChoiceOption(value: tag, label: tag)],
              onChanged: (next) => setState(() => _filter = next),
            ),
          ],
          const SizedBox(height: 4),
          for (final member in visible)
            _MemberTile(controller: controller, member: member),
        ],
      );
    },
  );
}

final class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.controller, required this.member});

  final RosterSelectorController controller;
  final RosterMember member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = controller.party.contains(member.id);
    final enabled = controller.canToggle(member.id);
    final subtitle = [
      ?member.role,
      ...member.tags,
    ].join(' · ');
    return NyxCollapsibleCard(
      key: ValueKey(member.id),
      title: member.name,
      subtitle: subtitle.isEmpty ? null : subtitle,
      initiallyExpanded: false,
      leading: Icon(
        active ? Icons.check_circle : Icons.radio_button_unchecked,
        color: active ? theme.colorScheme.primary : theme.colorScheme.outline,
        semanticLabel: active ? '在场' : '未上场',
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (member.summary case final summary?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(summary, style: theme.textTheme.bodyMedium),
            ),
          if (member.stats.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: NyxKeyValueGrid(
                entries: [
                  for (final entry in member.stats.entries)
                    (label: entry.key, value: entry.value),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: NyxActionButton(
              label: member.locked
                  ? '固定在场'
                  : active
                  ? '移出队伍'
                  : controller.full
                  ? '队伍已满'
                  : '加入队伍',
              iconName: active ? 'remove' : 'add',
              emphasis: !active,
              onPressed: enabled
                  ? () => runNativeCardAction(() => controller.toggle(member.id))
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
