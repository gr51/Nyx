// 在输入区上方显示群聊当前发言者，允许在未静音成员间手动切换并进入成员设置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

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
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    final current = speaker?.id;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 8, 4),
      child: Row(
        children: [
          Icon(Icons.groups_rounded, size: 17, color: nyx.muted),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final member in group.members)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: NyxOptionChip(
                          key: ValueKey('group-speaker:${member.id}'),
                          compact: true,
                          label: member.muted
                              ? s.text(
                                  '${member.name}（静音）',
                                  '${member.name} (muted)',
                                )
                              : member.name,
                          selected: member.id == current,
                          onTap:
                              enabled && member.canSpeak && member.id != current
                              ? () => onSelect(member.id)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: s.text('群聊设置', 'Group settings'),
            constraints: const BoxConstraints.tightFor(width: 38, height: 38),
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              foregroundColor: nyx.muted,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: onOpenSettings,
            icon: Icon(Icons.tune_rounded, size: 18, color: nyx.muted),
          ),
        ],
      ),
    );
  }
}
