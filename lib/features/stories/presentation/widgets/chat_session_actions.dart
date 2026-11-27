// 为指定会话提供重命名和确认删除，失败时保留操作入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';

import '../../domain/models/chat_session.dart';

class ChatSessionActions extends StatelessWidget {
  const ChatSessionActions({super.key, required this.session, this.onRename, this.onDelete,
    this.onTogglePin, this.onToggleArchive, this.pinned = false, this.archived = false});

  final ChatSession session;
  final Future<bool> Function(String)? onRename;
  final Future<bool> Function()? onDelete;
  final Future<bool> Function()? onTogglePin;
  final Future<bool> Function()? onToggleArchive;
  final bool pinned;
  final bool archived;

  Future<void> _select(BuildContext context, bool delete) async {
    final messenger = ScaffoldMessenger.of(context);
    final bool saved;
    if (delete) {
      final callback = onDelete;
      if (callback == null || !await confirmDelete(context, session.title,
          message: '将删除此对话的消息和草稿，无法撤销。角色和共享资源不受影响。') || !context.mounted) {
        return;
      }
      saved = await callback();
    } else {
      final callback = onRename;
      if (callback == null) return;
      final value = await showDialog<String>(context: context,
          builder: (_) => _RenameSessionDialog(title: session.customTitle ?? ''));
      if (value == null || !context.mounted) return;
      saved = await callback(value);
    }
    if (!saved && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(delete
          ? '删除失败，对话已保留，请重试。' : '重命名未保存，请重试。')));
    }
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: ValueKey('session-actions:${session.id}'),
    tooltip: '对话操作',
    icon: const Icon(Icons.more_horiz_rounded, size: 20),
    iconSize: 20,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
    enabled: onRename != null || onDelete != null || onTogglePin != null || onToggleArchive != null,
    onSelected: (action) async {
      if (action == 'rename' || action == 'delete') {
        await _select(context, action == 'delete');
      } else if (action == 'pin') {
        await onTogglePin?.call();
      } else if (action == 'archive') {
        await onToggleArchive?.call();
      }
    },
    itemBuilder: (_) => [
      if (onTogglePin != null) PopupMenuItem(value: 'pin', child: Text(pinned ? '取消置顶' : '置顶')),
      if (onToggleArchive != null) PopupMenuItem(value: 'archive', child: Text(archived ? '取消归档' : '归档')),
      if (onRename != null) const PopupMenuItem(value: 'rename', child: Text('重命名')),
      if (onDelete != null) const PopupMenuItem(value: 'delete', child: Text('删除')),
    ],
  );
}

class _RenameSessionDialog extends StatefulWidget {
  const _RenameSessionDialog({required this.title});
  final String title;

  @override
  State<_RenameSessionDialog> createState() => _RenameSessionDialogState();
}

class _RenameSessionDialogState extends State<_RenameSessionDialog> {
  late final _controller = TextEditingController(text: widget.title);
  bool _invalid = false;

  void _submit() {
    final name = _controller.text.trim();
    if (!ChatSession.isValidTitle(name)) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('重命名对话'),
    content: TextField(controller: _controller, autofocus: true,
        textInputAction: TextInputAction.done, onSubmitted: (_) => _submit(),
        onChanged: (_) { if (_invalid) setState(() => _invalid = false); },
        decoration: InputDecoration(labelText: '对话名称',
          errorText: _invalid ? '请输入 1–120 字的单行名称' : null)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(onPressed: _submit, child: const Text('确定')),
    ],
  );
}
