// 为指定会话提供重命名和确认删除，失败时保留操作入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
            session.displayTitle,
            message: NyxStrings.tr(
              context,
              '此对话及草稿将从列表移除，角色和共享资源不受影响。',
              'This conversation and its draft will be removed. Characters and shared resources are unaffected.',
            ),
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
        delete
            ? NyxStrings.tr(
                context,
                '删除失败，对话已保留，请重试。',
                'Delete failed. Conversation was kept. Please try again.',
              )
            : NyxStrings.tr(
                context,
                '重命名未保存，请重试。',
                'Rename was not saved. Please try again.',
              ),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final colors = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      key: ValueKey('session-actions:${session.id}'),
      tooltip: s.text('对话操作', 'Conversation actions'),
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
              label: pinned
                  ? s.text('取消置顶', 'Unpin')
                  : s.text('置顶', 'Pin'),
            ),
          ),
        if (onToggleArchive != null)
          PopupMenuItem(
            value: 'archive',
            child: _MenuActionRow(
              icon: archived
                  ? Icons.unarchive_outlined
                  : Icons.archive_outlined,
              label: archived
                  ? s.text('取消归档', 'Unarchive')
                  : s.text('归档', 'Archive'),
            ),
          ),
        if (onRename != null)
          PopupMenuItem(
            value: 'rename',
            child: _MenuActionRow(
              icon: Icons.drive_file_rename_outline_rounded,
              label: s.text('重命名', 'Rename'),
            ),
          ),
        if (onDelete != null)
          PopupMenuItem(
            value: 'delete',
            child: _MenuActionRow(
              icon: Icons.delete_outline_rounded,
              label: s.delete,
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('重命名对话', 'Rename conversation')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        decoration: InputDecoration(
          labelText: s.text('对话名称', 'Conversation title'),
          errorText: _invalid
              ? s.text(
                  '请输入 1–120 字的单行名称',
                  'Enter a single-line title (1–120 chars)',
                )
              : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(s.confirm)),
      ],
    );
  }
}
