// 展示近期摘要的手动生成、取消、来源范围与可编辑预览，不自动提交结果。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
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
                  '摘要预览 · ${_range(draft)}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(height: 12),
              const NyxFieldLabel('摘要正文'),
              TextFormField(
                key: ObjectKey(draft),
                initialValue: model.summaryText,
                enabled: !model.savingSummary,
                minLines: 3,
                maxLines: 7,
                decoration: const InputDecoration(hintText: '输入或编辑摘要内容…'),
                onChanged: model.editSummary,
              ),
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: model.savingSummary ? null : model.cancelSummary,
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: model.canSaveSummary ? model.saveSummary : null,
                    child: const Text('保存为记忆'),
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
                  child: const Text('正在生成摘要'),
                ),
                trailing: TextButton(
                  onPressed: model.cancelSummary,
                  child: const Text('取消'),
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
                  label: const Text('生成近期摘要'),
                ),
              ),
            if (model.summaryFailure case final failure?)
              ChatGenerationStatus(
                failure: failure,
                onConfigure: onConfigureModel,
              ),
            if (model.summaryError case final error?) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _range(MemorySummaryDraft draft) => draft.firstTurn == draft.lastTurn
      ? '第 ${draft.firstTurn} 轮'
      : '第 ${draft.firstTurn}–${draft.lastTurn} 轮';
}
