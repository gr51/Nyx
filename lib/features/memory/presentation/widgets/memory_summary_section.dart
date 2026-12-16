// 展示近期摘要的手动生成、取消、来源范围与可编辑预览，不自动提交结果。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_generation_status.dart';

import '../../domain/models/memory_summary_draft.dart';
import '../view_models/memory_settings_view_model.dart';

class MemorySummarySection extends StatelessWidget {
  const MemorySummarySection({
    super.key,
    required this.model,
    required this.start,
    required this.canGenerate,
    required this.onConfigureModel,
  });

  final MemorySettingsViewModel model;
  final StartMemorySummary start;
  final bool canGenerate;
  final VoidCallback onConfigureModel;

  @override
  Widget build(BuildContext context) {
    final draft = model.summaryDraft;
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (draft != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  s.text(
                    '摘要预览 · ${_range(s, draft)}',
                    'Summary preview · ${_range(s, draft)}',
                  ),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(height: 12),
              NyxFieldLabel(s.text('摘要正文', 'Summary content')),
              TextFormField(
                key: ObjectKey(draft),
                initialValue: model.summaryText,
                enabled: !model.savingSummary,
                minLines: 3,
                maxLines: 7,
                decoration: InputDecoration(
                  hintText: s.text('输入或编辑摘要内容…', 'Enter or edit summary…'),
                ),
                onChanged: model.editSummary,
              ),
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: model.savingSummary ? null : model.cancelSummary,
                    child: Text(s.cancel),
                  ),
                  FilledButton(
                    onPressed: model.canSaveSummary ? model.saveSummary : null,
                    child: Text(s.text('保存为记忆', 'Save as memory')),
                  ),
                ],
              ),
            ] else if (model.generatingSummary)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                title: Semantics(
                  liveRegion: true,
                  child: Text(s.text('正在生成摘要', 'Generating summary')),
                ),
                trailing: TextButton(
                  onPressed: model.cancelSummary,
                  child: Text(s.cancel),
                ),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: canGenerate && model.canEditEntries
                      ? () => model.generateSummary(start)
                      : null,
                  icon: const Icon(Icons.summarize_outlined, size: 18),
                  label: Text(s.text('生成近期摘要', 'Summarize recent turns')),
                ),
              ),
            if (model.summaryFailure case final failure?)
              ChatGenerationStatus(
                failure: failure,
                onConfigure: onConfigureModel,
              ),
            if (model.summaryError case final error?) ...[
              const SizedBox(height: 8),
              NyxStatusBanner(compact: true, message: error),
            ],
          ],
        ),
      ),
    );
  }

  String _range(NyxStrings s, MemorySummaryDraft draft) =>
      draft.firstTurn == draft.lastTurn
      ? s.text('第 ${draft.firstTurn} 轮', 'Turn ${draft.firstTurn}')
      : s.text(
          '第 ${draft.firstTurn}–${draft.lastTurn} 轮',
          'Turns ${draft.firstTurn}–${draft.lastTurn}',
        );
}
