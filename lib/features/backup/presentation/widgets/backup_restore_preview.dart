// 展示已验证备份的恢复范围，并在替换现有数据前要求明确确认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/backup_preview.dart';
import '../../domain/backup_section.dart';
import 'backup_section_picker.dart';

class BackupRestorePreview extends StatefulWidget {
  const BackupRestorePreview({
    super.key,
    required this.preview,
    required this.selected,
    required this.onChanged,
    required this.onRestore,
    required this.onCancel,
    this.busy = false,
  });

  final BackupPreview preview;
  final Set<BackupSection> selected;
  final ValueChanged<Set<BackupSection>> onChanged;
  final Future<void> Function(Set<BackupSection>) onRestore;
  final VoidCallback onCancel;
  final bool busy;

  @override
  State<BackupRestorePreview> createState() => _BackupRestorePreviewState();
}

class _BackupRestorePreviewState extends State<BackupRestorePreview> {
  bool _confirming = false;

  Future<void> _confirm() async {
    final scope = Set<BackupSection>.unmodifiable(widget.selected);
    final preview = widget.preview;
    if (widget.busy || _confirming || scope.isEmpty) {
      return;
    }
    setState(() => _confirming = true);
    try {
      final s = NyxStrings.of(context);
      final sectionNames = scope
          .map((section) => backupSectionLabel(section, strings: s))
          .join(s.text('、', ', '));
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.text('替换所选数据？', 'Replace Selected Data?')),
          content: SingleChildScrollView(
            child: Text(
              s.text(
                '$sectionNames将被备份中的内容替换，不是追加。其他类别保持不变。',
                '$sectionNames will be replaced with data from the backup, not merged. Other categories remain unchanged.',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(s.cancel),
            ),
            FilledButton(
              key: const Key('backup-confirm-restore'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(s.text('替换并恢复', 'Replace & Restore')),
            ),
          ],
        ),
      );
      if (confirmed == true &&
          mounted &&
          !widget.busy &&
          identical(preview, widget.preview)) {
        await widget.onRestore(scope);
      }
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text('恢复备份', 'Restore Backup'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          MaterialLocalizations.of(
            context,
          ).formatFullDate(widget.preview.createdAt.toLocal()),
        ),
        const SizedBox(height: 8),
        Text(
          s.text(
            '所选类别将整体替换。备份不含 API Key。',
            'Selected categories will be replaced in full. Backups exclude API keys.',
          ),
          style: muted,
        ),
        if (widget.preview.containsRetiredCompatibility) ...[
          const SizedBox(height: 8),
          Text(
            widget.preview.availableSections.isEmpty
                ? s.text('此备份没有可恢复的内容。', 'This backup has no restorable content.')
                : s.text(
                    '备份中已停用的旧版数据会被跳过，其他内容正常恢复。',
                    'Deprecated legacy data in this backup will be skipped; all other data will restore normally.',
                  ),
            key: const Key('backup-retired-compatibility-notice'),
            style: muted,
          ),
        ],
        const SizedBox(height: 8),
        BackupSectionPicker(
          sections: widget.preview.availableSections,
          selected: widget.selected,
          usage: widget.preview.sections,
          enabled: !widget.busy && !_confirming,
          onChanged: widget.onChanged,
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              onPressed: widget.busy || _confirming ? null : widget.onCancel,
              child: Text(s.text('取消恢复', 'Cancel Restore')),
            ),
            FilledButton(
              key: const Key('backup-restore'),
              onPressed: widget.busy || _confirming || widget.selected.isEmpty
                  ? null
                  : _confirm,
              child: Text(s.text('恢复所选类别', 'Restore Selected')),
            ),
          ],
        ),
      ],
    );
  }
}
