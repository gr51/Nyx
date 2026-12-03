// 以对话框展示当前会话的只读统计：天数、用户与角色消息数、总字数、首条与最近消息时间。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/services/chat_session_stats.dart';

Future<void> showChatSessionStats(
  BuildContext context, {
  required String title,
  required ChatSessionStats stats,
}) => showDialog<void>(
  context: context,
  builder: (context) => ChatSessionStatsDialog(title: title, stats: stats),
);

class ChatSessionStatsDialog extends StatelessWidget {
  const ChatSessionStatsDialog({
    super.key,
    required this.title,
    required this.stats,
  });

  final String title;
  final ChatSessionStats stats;

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String formatTime(DateTime? value) {
    if (value == null) return '—';
    final t = value.toLocal();
    return '${t.year}-${_two(t.month)}-${_two(t.day)} '
        '${_two(t.hour)}:${_two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            _StatRow(
              key: const Key('session-stats-days'),
              icon: Icons.calendar_today_outlined,
              label: '天数',
              value: '${stats.days}',
            ),
            _StatRow(
              key: const Key('session-stats-user-messages'),
              icon: Icons.person_outline_rounded,
              label: '用户消息',
              value: '${stats.userMessages}',
            ),
            _StatRow(
              key: const Key('session-stats-character-messages'),
              icon: Icons.chat_bubble_outline_rounded,
              label: '角色消息',
              value: '${stats.characterMessages}',
            ),
            _StatRow(
              key: const Key('session-stats-characters'),
              icon: Icons.text_fields_rounded,
              label: '总字数',
              value: '${stats.characters}',
            ),
            _StatRow(
              key: const Key('session-stats-first'),
              icon: Icons.first_page_rounded,
              label: '首条消息',
              value: formatTime(stats.firstMessageAt),
            ),
            _StatRow(
              key: const Key('session-stats-last'),
              icon: Icons.last_page_rounded,
              label: '最近消息',
              value: formatTime(stats.lastMessageAt),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(88, 48)),
          onPressed: () => Navigator.pop(context),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Semantics(
      label: '$label，$value',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: nyx.surfaceAlt,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          spacing: 12,
          children: [
            Icon(icon, size: 20, color: nyx.muted),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: nyx.accent,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
