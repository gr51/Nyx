// 删除前的统一确认弹窗，说明删除对象与无法撤销的后果。
import 'package:material_ui/material_ui.dart';

/// Asks before deleting [name]. Resolves to true only on an explicit confirm.
Future<bool> confirmDelete(
  BuildContext context,
  String name, {
  String? message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除“$name”？'),
        content: Text(message ?? '此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    ) ??
    false;
