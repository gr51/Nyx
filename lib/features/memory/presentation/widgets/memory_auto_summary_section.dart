// 展示当前会话的自动摘要间隔、上次自动摘要位置，以及后台生成状态与取消入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';

import '../../domain/models/memory_summary_draft.dart';
import 'memory_auto_summary_controls.dart';

class MemoryAutoSummarySection extends StatelessWidget {
  const MemoryAutoSummarySection({
    super.key,
    required this.controls,
    required this.onConfigureModel,
  });

  final MemoryAutoSummaryControls controls;
  final VoidCallback onConfigureModel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controls,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final interval = controls.interval;
    final last = controls.lastSummaryCount;
    final failure = controls.failure;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('自动摘要', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              interval == 0 ? '关闭' : '每 $interval 条新消息生成一条摘要记忆',
              style: muted,
            ),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              key: const Key('memory-auto-summary-interval'),
              showSelectedIcon: false,
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 6),
                ),
              ),
              segments: [
                for (final value in controls.intervals)
                  ButtonSegment<int>(
                    value: value,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(value == 0 ? '关闭' : '$value 条'),
                    ),
                  ),
              ],
              selected: {interval},
              onSelectionChanged: controls.canChange
                  ? (selection) => controls.setInterval(selection.first)
                  : null,
            ),
            if (controls.running) ...[
              const SizedBox(height: 8),
              ListTile(
                key: const Key('memory-auto-summary-running'),
                contentPadding: EdgeInsets.zero,
                leading: const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                title: Semantics(
                  liveRegion: true,
                  child: const Text('正在后台生成摘要'),
                ),
                trailing: TextButton(
                  onPressed: controls.cancel,
                  child: const Text('取消'),
                ),
              ),
            ] else if (last != null) ...[
              const SizedBox(height: 8),
              Text(
                '上次自动摘要 $last 条',
                key: const Key('memory-auto-summary-last'),
                style: muted,
              ),
            ],
            if (failure != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _failureText(failure),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                  if (_needsModel(failure))
                    TextButton(
                      onPressed: onConfigureModel,
                      child: const Text('模型配置'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static bool _needsModel(Object failure) =>
      failure is ChatFailure &&
      (failure.kind == ChatFailureKind.connectionLoad ||
          failure.kind == ChatFailureKind.request);

  static String _failureText(Object failure) => switch (failure) {
    MemorySummaryIssue.settingsUnavailable => '自动摘要失败：读取记忆设置失败。',
    MemorySummaryIssue.noTurns => '自动摘要失败：没有可用的已完成回合。',
    MemorySummaryIssue.disabledByLimit => '自动摘要失败：短期保留轮次为 0，请在工坊调整。',
    MemorySummaryIssue.contextTooSmall => '自动摘要失败：摘要放不下最近一轮，请缩短摘要指令或增大上下文窗口。',
    ChatFailure(kind: ChatFailureKind.length) => '自动摘要失败：回复超出长度上限。',
    ChatFailure() => '自动摘要失败：模型请求未完成，下一条新消息后会重试。',
    _ => '自动摘要失败：保存摘要记忆失败。',
  };
}
