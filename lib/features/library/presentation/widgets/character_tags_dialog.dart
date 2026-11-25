// 编辑角色的本地标签，保留来源标签只读，并在写入失败时保留输入供重试。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/character_organization.dart';

class CharacterTagsDialog extends StatefulWidget {
  const CharacterTagsDialog({
    super.key,
    required this.name,
    required this.sourceTags,
    required this.localTags,
    required this.onSave,
  });

  final String name;
  final List<String> sourceTags;
  final List<String> localTags;
  final Future<bool> Function(List<String>) onSave;

  @override
  State<CharacterTagsDialog> createState() => _CharacterTagsDialogState();
}

class _CharacterTagsDialogState extends State<CharacterTagsDialog> {
  late final _controller = TextEditingController(
    text: widget.localTags.join('\n'),
  );
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final List<String> tags;
    try {
      tags = CharacterOrganization.normalizeTags(_controller.text.split('\n'));
    } on FormatException {
      setState(() => _error = '最多 20 个标签，每个不超过 40 字，不能含控制字符。');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.onSave(tags);
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = '无法保存标签，请重试。';
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text('${widget.name} · 标签'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.sourceTags.isNotEmpty) ...[
            Text('角色卡标签', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 4),
            Text(widget.sourceTags.join(' · ')),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: _controller,
            enabled: !_saving,
            minLines: 3,
            maxLines: 6,
            maxLength:
                CharacterOrganization.maxTags *
                (CharacterOrganization.maxTagLength + 1),
            decoration: InputDecoration(
              labelText: '本地标签',
              helperText: '每行一个；留空移除本地标签',
              helperMaxLines: 3,
              errorText: _error,
              errorMaxLines: 4,
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
