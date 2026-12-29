// 以紧凑 2×2 指标网格与时间轴展示当前会话只读统计。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return AlertDialog(
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium,
      ),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: _StatGridTile(
                      key: const Key('session-stats-days'),
                      icon: Icons.calendar_today_outlined,
                      label: s.text('对话跨度', 'Active days'),
                      value: s.text('${stats.days} 天', '${stats.days}d'),
                    ),
                  ),
                  Expanded(
                    child: _StatGridTile(
                      key: const Key('session-stats-characters'),
                      icon: Icons.text_fields_rounded,
                      label: s.text('总字数', 'Characters'),
                      value: '${stats.characters}',
                    ),
                  ),
                ],
              ),
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: _StatGridTile(
                      key: const Key('session-stats-user-messages'),
                      icon: Icons.person_outline_rounded,
                      label: s.text('用户消息', 'User messages'),
                      value: '${stats.userMessages}',
                    ),
                  ),
                  Expanded(
                    child: _StatGridTile(
                      key: const Key('session-stats-character-messages'),
                      icon: Icons.chat_bubble_outline_rounded,
                      label: s.text('角色消息', 'Character replies'),
                      value: '${stats.characterMessages}',
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: nyx.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: nyx.border.withValues(alpha: 0.65),
                    width: 0.7,
                  ),
                ),
                child: Column(
                  spacing: 6,
                  children: [
                    _TimeRow(
                      key: const Key('session-stats-first'),
                      label: s.text('首条消息', 'First message'),
                      value: formatTime(stats.firstMessageAt),
                    ),
                    Divider(
                      height: 1,
                      color: nyx.border.withValues(alpha: 0.5),
                    ),
                    _TimeRow(
                      key: const Key('session-stats-last'),
                      label: s.text('最近消息', 'Latest message'),
                      value: formatTime(stats.lastMessageAt),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.close),
        ),
      ],
    );
  }
}

class _StatGridTile extends StatelessWidget {
  const _StatGridTile({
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: nyx.surfaceAlt,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: nyx.border.withValues(alpha: 0.65),
            width: 0.7,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: 5,
              children: [
                Icon(icon, size: 14, color: nyx.muted),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                color: nyx.text,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Semantics(
      label: '$label，$value',
      excludeSemantics: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 8,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: nyx.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
