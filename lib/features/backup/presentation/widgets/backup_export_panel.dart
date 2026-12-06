// 组织手动导出备份的范围选择，确认后固定本次范围并反馈平台保存结果。
import 'package:material_ui/material_ui.dart';

import '../../domain/backup_repository.dart';
import '../../domain/backup_section.dart';
import '../../domain/backup_usage.dart';
import 'backup_section_picker.dart';

class BackupExportPanel extends StatefulWidget {
  const BackupExportPanel({
    super.key,
    required this.usage,
    required this.onExport,
    this.busy = false,
  });

  final List<BackupSectionUsage> usage;
  final Future<BackupExportOutcome> Function(Set<BackupSection>) onExport;
  final bool busy;

  @override
  State<BackupExportPanel> createState() => _BackupExportPanelState();
}

class _BackupExportPanelState extends State<BackupExportPanel> {
  Set<BackupSection> _selected = BackupSection.values.toSet();
  bool _exporting = false;

  Future<void> _export() async {
    if (widget.busy || _exporting || _selected.isEmpty) return;
    setState(() => _exporting = true);
    try {
      final result = await widget.onExport(Set.unmodifiable(_selected));
      if (mounted && result == BackupExportOutcome.saved) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('备份已导出')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = !widget.busy && !_exporting;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('导出备份', style: theme.textTheme.titleSmall),
                ),
                Text(
                  '不含 API Key',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                visualDensity: VisualDensity.compact,
                title: const Text('导出范围'),
                subtitle: Text(
                  _selected.length == BackupSection.values.length
                      ? '全部类别'
                      : '已选 ${_selected.length} 类',
                ),
                children: [
                  BackupSectionPicker(
                    sections: BackupSection.values.toSet(),
                    selected: _selected,
                    usage: widget.usage,
                    enabled: enabled,
                    onChanged: (next) => setState(() => _selected = next),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('backup-export'),
              onPressed: enabled && _selected.isNotEmpty ? _export : null,
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: const Text('导出备份'),
            ),
          ],
        ),
      ),
    );
  }
}
