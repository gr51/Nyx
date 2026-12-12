// 组装全局备份页面的导出、恢复预览和失败重试，生命周期与数据写入由外壳和模型负责。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/backup_preview.dart';
import '../../domain/backup_section.dart';
import '../view_models/backup_view_model.dart';
import '../widgets/backup_export_panel.dart';
import '../widgets/backup_operation_status.dart';
import '../widgets/backup_restore_preview.dart';
import '../widgets/backup_section_picker.dart';

/// The shell owns [model] so a committed restore can outlive this route safely.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.model, this.onClose});

  final BackupViewModel model;
  final VoidCallback? onClose;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  @override
  void initState() {
    super.initState();
    if (!widget.model.busy &&
        widget.model.preview == null &&
        !widget.model.restoreCommitted) {
      unawaited(widget.model.loadUsage());
    }
  }

  void _close() {
    if (!widget.model.canClose) return;
    if (widget.onClose case final close?) {
      close();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final model = widget.model;
      final completed = model.restoreCommitted && model.canClose;
      final interrupted =
          model.rollbackPending || model.rebuildFailed || model.resumeFailed;
      return PopScope(
        canPop: model.canClose,
        child: NyxPageScaffold(
          title: '备份与恢复',
          actions: [
            if (context
                    .findAncestorWidgetOfExactType<MaterialApp>()
                    ?.routes
                    ?.containsKey('/settings/restore-diagnosis') ==
                true)
              IconButton(
                tooltip: '恢复诊断',
                onPressed: model.canClose
                    ? () => Navigator.of(
                        context,
                      ).pushNamed('/settings/restore-diagnosis')
                    : null,
                icon: const Icon(Icons.fact_check_outlined),
              ),
            if (widget.onClose != null)
              IconButton(
                tooltip: '关闭',
                onPressed: model.canClose ? _close : null,
                icon: const Icon(Icons.close),
              ),
          ],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              if (completed) ...[
                Text('备份已恢复', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                FilledButton(onPressed: _close, child: const Text('返回应用')),
              ] else if (!interrupted && !model.restoreCommitted) ...[
                if (model.preview case final preview?)
                  _RestoreSelection(
                    key: ObjectKey(preview),
                    preview: preview,
                    model: model,
                  )
                else ...[
                  BackupExportPanel(
                    usage: model.usage,
                    busy: model.busy,
                    onExport: model.export,
                  ),
                  const SizedBox(height: 14),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [
                          Text(
                            '从备份恢复',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          OutlinedButton.icon(
                            key: const Key('backup-pick'),
                            onPressed: model.busy ? null : model.pickRestore,
                            icon: const Icon(
                              Icons.file_download_outlined,
                              size: 18,
                            ),
                            label: const Text('选择备份文件'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
              BackupOperationStatus(model: model),
              if (!model.busy && model.skippedEntries.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '以下条目未能导出：${[for (final entry in model.skippedEntries.entries) '${backupSectionLabel(entry.key)} ${entry.value} 项'].join('、')}。请修复后重新导出。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Selection belongs to this immutable preview and resets when it is replaced.
class _RestoreSelection extends StatefulWidget {
  const _RestoreSelection({
    super.key,
    required this.preview,
    required this.model,
  });

  final BackupPreview preview;
  final BackupViewModel model;

  @override
  State<_RestoreSelection> createState() => _RestoreSelectionState();
}

class _RestoreSelectionState extends State<_RestoreSelection> {
  late Set<BackupSection> _selected = {...widget.preview.availableSections};

  @override
  Widget build(BuildContext context) => BackupRestorePreview(
    preview: widget.preview,
    selected: _selected,
    onChanged: (next) => setState(() => _selected = next),
    onRestore: (sections) async {
      await widget.model.restore(sections);
    },
    onCancel: widget.model.discardPreview,
    busy: widget.model.busy,
  );
}
