// 为指定会话提供重命名和确认删除，失败时保留操作入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/chat_session.dart';

class ChatSessionActions extends StatelessWidget {
  const ChatSessionActions({
    super.key,
    required this.session,
    this.onRename,
    this.onDelete,
    this.onTogglePin,
    this.onToggleArchive,
    this.pinned = false,
    this.archived = false,
  });

  final ChatSession session;
  final Future<bool> Function(String)? onRename;
  final Future<bool> Function()? onDelete;
  final Future<bool> Function()? onTogglePin;
  final Future<bool> Function()? onToggleArchive;
  final bool pinned;
  final bool archived;

  Future<void> _select(BuildContext context, bool delete) async {
    final bool saved;
    if (delete) {
      final callback = onDelete;
      if (callback == null ||
          !await confirmDelete(
            context,
            session.title,
            message: '此对话及草稿将从列表移除，角色和共享资源不受影响。',
          ) ||
          !context.mounted) {
        return;
      }
      saved = await callback();
    } else {
      final callback = onRename;
      if (callback == null) return;
      final value = await showDialog<String>(
        context: context,
        builder: (_) => _RenameSessionDialog(title: session.customTitle ?? ''),
      );
      if (value == null || !context.mounted) return;
      saved = await callback(value);
    }
    if (!saved && context.mounted) {
      showNyxNotice(
        context,
        delete ? '删除失败，对话已保留，请重试。' : '重命名未保存，请重试。',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      key: ValueKey('session-actions:${session.id}'),
      tooltip: '对话操作',
      icon: Icon(
        Icons.more_horiz_rounded,
        size: 20,
        color: colors.onSurfaceVariant,
      ),
      style: IconButton.styleFrom(
        minimumSize: const Size(40, 40),
        fixedSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      constraints: const BoxConstraints(minWidth: 152, maxWidth: 220),
      position: PopupMenuPosition.under,
      enabled:
          onRename != null ||
          onDelete != null ||
          onTogglePin != null ||
          onToggleArchive != null,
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
        if (onTogglePin != null)
          PopupMenuItem(
            value: 'pin',
            child: _MenuActionRow(
              icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              label: pinned ? '取消置顶' : '置顶',
            ),
          ),
        if (onToggleArchive != null)
          PopupMenuItem(
            value: 'archive',
            child: _MenuActionRow(
              icon: archived
                  ? Icons.unarchive_outlined
                  : Icons.archive_outlined,
              label: archived ? '取消归档' : '归档',
            ),
          ),
        if (onRename != null)
          const PopupMenuItem(
            value: 'rename',
            child: _MenuActionRow(
              icon: Icons.drive_file_rename_outline_rounded,
              label: '重命名',
            ),
          ),
        if (onDelete != null)
          PopupMenuItem(
            value: 'delete',
            child: _MenuActionRow(
              icon: Icons.delete_outline_rounded,
              label: '删除',
              color: colors.error,
            ),
          ),
      ],
    );
  }
}

class _MenuActionRow extends StatelessWidget {
  const _MenuActionRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: tint),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: color == null ? null : TextStyle(color: color),
          ),
        ),
      ],
    );
  }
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
    content: TextField(
      controller: _controller,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      onChanged: (_) {
        if (_invalid) setState(() => _invalid = false);
      },
      decoration: InputDecoration(
        labelText: '对话名称',
        errorText: _invalid ? '请输入 1–120 字的单行名称' : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('确定')),
    ],
  );
}
