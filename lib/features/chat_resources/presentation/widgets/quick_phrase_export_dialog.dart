// 选择一批快捷短语以导出纯文本文件，取消或返回不写入文件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';

class QuickPhraseExportDialog extends StatefulWidget {
  const QuickPhraseExportDialog({
    super.key,
    required this.phrases,
    required this.exporter,
  });
  final List<QuickPhrase> phrases;
  final QuickPhraseBatchExport exporter;
  @override
  State<QuickPhraseExportDialog> createState() =>
      _QuickPhraseExportDialogState();
}

class _QuickPhraseExportDialogState extends State<QuickPhraseExportDialog> {
  final _selected = <String>{};
  bool _busy = false;
  String? _error;
  Future<void> _save() async {
    if (_busy || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final phrases = [
      for (final value in widget.phrases)
        if (_selected.contains(value.id)) value,
    ];
    try {
      final outcome = await widget.exporter.exportQuickPhrases(phrases);
      if (!mounted) return;
      setState(() => _busy = false);
      if (outcome == ResourceExportResult.saved) Navigator.of(context).pop();
    } on ResourceExportException catch (failure) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = switch (failure.issue) {
            ResourceExportIssue.tooLarge => '所选资源过大，请减少选项。',
            ResourceExportIssue.unsupported => '选中的短语含宏或其他非纯文本内容，请取消选择。',
            ResourceExportIssue.save => '无法导出文件，请重试。',
          };
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '无法导出文件，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('选择导出的快捷短语'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('正文以明文保存，仅选要分享的短语。'),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: widget.phrases.length,
                  itemBuilder: (context, index) {
                    final value = widget.phrases[index];
                    return CheckboxListTile(
                      title: Text(value.name),
                      subtitle: Text(value.actionName),
                      value: _selected.contains(value.id),
                      onChanged: _busy
                          ? null
                          : (checked) => setState(() {
                              if (checked == true) {
                                _selected.add(value.id);
                              } else {
                                _selected.remove(value.id);
                              }
                              _error = null;
                            }),
                    );
                  },
                ),
              ),
            ),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy || _selected.isEmpty ? null : _save,
          child: Text('导出 ${_selected.length} 项'),
        ),
      ],
    ),
  );
}
