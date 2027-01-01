// 离开有未保存修改的编辑页前的统一确认弹窗。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

/// Asks whether to drop unsaved changes. True only on an explicit discard.
Future<bool> confirmDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('放弃未保存的修改？', 'Discard unsaved changes?')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.text('继续编辑', 'Keep editing')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.text('放弃', 'Discard')),
            ),
          ],
        );
      },
    ) ??
    false;
