// 在输入区上方显示群聊当前发言者，允许在未静音成员间手动切换并进入成员设置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_group.dart';

class ChatGroupSpeakerBar extends StatelessWidget {
  const ChatGroupSpeakerBar({
    super.key,
    required this.group,
    required this.speaker,
    required this.enabled,
    required this.onSelect,
    required this.onOpenSettings,
  });

  final ChatGroup group;
  final ChatGroupMember? speaker;
  final bool enabled;
  final ValueChanged<String> onSelect;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final colors = theme.colorScheme;
    final current = speaker?.id;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 6),
      child: Row(
        children: [
          Icon(Icons.groups_rounded, size: 18, color: nyx.muted),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final member in group.members)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(
                        key: ValueKey('group-speaker:${member.id}'),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            member.muted ? '${member.name}（静音）' : member.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        selected: member.id == current,
                        onSelected:
                            enabled && member.canSpeak && member.id != current
                            ? (_) => onSelect(member.id)
                            : null,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: '群聊设置',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: onOpenSettings,
            icon: Icon(Icons.tune_rounded, size: 19, color: colors.onSurface),
          ),
        ],
      ),
    );
  }
}
