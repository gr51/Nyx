// 删除前的统一确认弹窗，说明删除对象与无法撤销的后果。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

/// Asks before deleting [name]. Resolves to true only on an explicit confirm.
Future<bool> confirmDelete(
  BuildContext context,
  String name, {
  String? message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        final displayName = name.replaceAll(RegExp(r'\s+'), ' ').trim();
        return AlertDialog(
          title: Text(
            s.text('删除“$displayName”？', 'Delete "$displayName"?'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          content: Text(
            message ?? s.text('此操作无法撤销。', 'This action cannot be undone.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.delete),
            ),
          ],
        );
      },
    ) ??
    false;
