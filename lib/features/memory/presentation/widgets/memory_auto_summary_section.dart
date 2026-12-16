// 展示当前会话的自动摘要间隔、上次自动摘要位置，以及后台生成状态与取消入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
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
    final s = NyxStrings.of(context);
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
            Text(s.text('自动摘要', 'Auto Summary'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              interval == 0
                  ? s.text('关闭', 'Off')
                  : s.text(
                      '每 $interval 条新消息生成一条摘要记忆',
                      'Generate a summary every $interval new messages',
                    ),
              style: muted,
            ),
            const SizedBox(height: 12),
            NyxSegmentedControl<int>(
              key: const Key('memory-auto-summary-interval'),
              compact: true,
              segments: [
                for (final value in controls.intervals)
                  NyxSegment<int>(
                    value: value,
                    label: value == 0
                        ? s.text('关闭', 'Off')
                        : s.text('$value 条', '$value msgs'),
                  ),
              ],
              selected: interval,
              onChanged: controls.canChange ? controls.setInterval : null,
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
                  child: Text(
                    s.text('正在后台生成摘要', 'Generating summary in background'),
                  ),
                ),
                trailing: TextButton(
                  onPressed: controls.cancel,
                  child: Text(s.cancel),
                ),
              ),
            ] else if (last != null) ...[
              const SizedBox(height: 8),
              Text(
                s.text('上次自动摘要 $last 条', 'Last auto summary at $last msgs'),
                key: const Key('memory-auto-summary-last'),
                style: muted,
              ),
            ],
            if (failure != null) ...[
              const SizedBox(height: 8),
              NyxStatusBanner(
                compact: true,
                message: _failureText(s, failure),
                actions: [
                  if (_needsModel(failure))
                    TextButton(
                      onPressed: onConfigureModel,
                      style: nyxBannerActionStyle(context),
                      child: Text(s.text('模型配置', 'Model settings')),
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

  static String _failureText(NyxStrings s, Object failure) => switch (failure) {
    MemorySummaryIssue.settingsUnavailable => s.text(
      '自动摘要失败：读取记忆设置失败。',
      'Auto summary failed: could not load memory settings.',
    ),
    MemorySummaryIssue.noTurns => s.text(
      '自动摘要失败：没有可用的已完成回合。',
      'Auto summary failed: no completed turns available.',
    ),
    MemorySummaryIssue.disabledByLimit => s.text(
      '自动摘要失败：短期保留轮次为 0，请在工坊调整。',
      'Auto summary failed: short-term turn limit is 0. Adjust it in Workshop.',
    ),
    MemorySummaryIssue.contextTooSmall => s.text(
      '自动摘要失败：摘要放不下最近一轮，请缩短摘要指令或增大上下文窗口。',
      'Auto summary failed: context window too small for the latest turn. Shorten the summary prompt or increase context size.',
    ),
    ChatFailure(kind: ChatFailureKind.length) => s.text(
      '自动摘要失败：回复超出长度上限。',
      'Auto summary failed: response exceeded length limit.',
    ),
    ChatFailure() => s.text(
      '自动摘要失败：模型请求未完成，下一条新消息后会重试。',
      'Auto summary failed: model request did not finish. Will retry on next message.',
    ),
    _ => s.text(
      '自动摘要失败：保存摘要记忆失败。',
      'Auto summary failed: could not save summary.',
    ),
  };
}
