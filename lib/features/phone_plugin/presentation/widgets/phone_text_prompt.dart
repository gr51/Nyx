// 小手机内的文字输入弹窗：发动态、写评论、新建备忘共用，返回去除空白后的文字，取消时返回 null。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/phone_state.dart';

Future<String?> showPhoneTextPrompt(
  BuildContext context, {
  required String title,
  required String hint,
}) async {
  final result = await showDialog<(String, bool)>(
    context: context,
    builder: (context) => _PhoneTextDialog(title: title, hint: hint, withTitle: false),
  );
  return result?.$1;
}

/// 新建备忘：返回（标题+换行+正文，是否为相册卡片）。标题可空。
Future<({String title, String text, bool photo})?> showPhoneNotePrompt(
  BuildContext context,
) async {
  final result = await showDialog<(String, bool)>(
    context: context,
    builder: (context) => const _PhoneTextDialog(title: '新建备忘', hint: '内容', withTitle: true),
  );
  if (result == null) return null;
  final split = result.$1.indexOf('\n');
  return (
    title: split < 0 ? '' : result.$1.substring(0, split),
    text: split < 0 ? result.$1 : result.$1.substring(split + 1),
    photo: result.$2,
  );
}

class _PhoneTextDialog extends StatefulWidget {
  const _PhoneTextDialog({required this.title, required this.hint, required this.withTitle});

  final String title;
  final String hint;
  final bool withTitle;

  @override
  State<_PhoneTextDialog> createState() => _PhoneTextDialogState();
}

class _PhoneTextDialogState extends State<_PhoneTextDialog> {
  final _title = TextEditingController();
  final _text = TextEditingController();
  bool _photo = false;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final title = _title.text.trim().replaceAll('\n', ' ');
    Navigator.pop(context, (widget.withTitle ? '$title\n$text' : text, _photo));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        if (widget.withTitle) ...[
          NyxSegmentedControl<bool>(
            compact: true,
            segments: const [
              NyxSegment(
                value: false,
                label: '备忘录',
                icon: Icons.sticky_note_2_outlined,
              ),
              NyxSegment(
                value: true,
                label: '相册卡片',
                icon: Icons.photo_outlined,
              ),
            ],
            selected: _photo,
            onChanged: (value) => setState(() => _photo = value),
          ),
          TextField(
            controller: _title,
            maxLength: PhoneLimits.nameLength,
            decoration: const InputDecoration(labelText: '标题', counterText: ''),
          ),
        ],
        TextField(
          controller: _text,
          autofocus: !widget.withTitle,
          minLines: 2,
          maxLines: 6,
          maxLength: PhoneLimits.textLength,
          decoration: InputDecoration(labelText: widget.hint),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(onPressed: _submit, child: const Text('完成')),
    ],
  );
}
