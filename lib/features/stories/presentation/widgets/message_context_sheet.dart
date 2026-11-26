// 展示消息操作底部面板，并明确禁用尚未接入的动作。
import 'package:material_ui/material_ui.dart';

/// A message action menu. Unwired actions remain visibly disabled.
class MessageContextSheet extends StatelessWidget {
  const MessageContextSheet({
    super.key,
    this.preview,
    this.onCopy,
    this.onEdit,
    this.onHide,
    this.onFold,
    this.onDelete,
    this.onRegenerate,
    this.onContinue,
    this.onDeleteReply,
    this.onBookmark,
    this.onFork,
    this.onSelectToHere,
    this.bookmarked = false,
    this.isFolded = false,
    this.isHidden = false,
  });

  final String? preview;
  final VoidCallback? onCopy;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onDelete;
  final VoidCallback? onRegenerate;
  final VoidCallback? onContinue;
  final VoidCallback? onDeleteReply;
  final VoidCallback? onBookmark;
  final VoidCallback? onFork;
  final VoidCallback? onSelectToHere;
  final bool bookmarked;
  final bool isFolded;
  final bool isHidden;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (preview != null && preview!.trim().isNotEmpty) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 88),
                  child: SingleChildScrollView(
                    child: Text(
                      preview!,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ),
              const Divider(height: 20),
            ],
            _ContextAction(
              icon: Icons.copy_rounded,
              label: '复制',
              onPressed: onCopy,
            ),
            _ContextAction(
              icon: Icons.edit_outlined,
              label: '编辑',
              onPressed: onEdit,
            ),
            _ContextAction(
              icon: Icons.visibility_off_outlined,
              label: isHidden ? '恢复显示' : '隐藏',
              onPressed: onHide,
            ),
            _ContextAction(
              icon: Icons.unfold_less_rounded,
              label: isFolded ? '展开' : '折叠',
              onPressed: onFold,
            ),
            if (onFork != null) _ContextAction(icon: Icons.call_split,
              label: '从当前回复创建分支', onPressed: onFork),
            if (onBookmark != null)
              _ContextAction(icon: bookmarked ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                label: bookmarked ? '移除书签' : '添加书签', onPressed: onBookmark),
            if (onContinue != null)
              _ContextAction(
                icon: Icons.auto_awesome_outlined,
                label: '继续生成',
                onPressed: onContinue,
              ),
            if (onRegenerate != null)
              _ContextAction(icon: Icons.refresh_rounded,
                label: '重新生成', onPressed: onRegenerate),
            if (onSelectToHere != null)
              _ContextAction(
                icon: Icons.checklist_rounded,
                label: '批量选中到此楼层',
                onPressed: onSelectToHere,
              ),
            if (onDeleteReply != null)
              _ContextAction(icon: Icons.remove_circle_outline_rounded,
                label: '删除当前版本', onPressed: onDeleteReply,
                foregroundColor: colors.error),
            _ContextAction(
              icon: Icons.delete_outline_rounded,
              label: '删除',
              onPressed: onDelete,
              foregroundColor: colors.error,
            ),
          ],
        ),
      ),
    );
  }
}

class _ContextAction extends StatelessWidget {
  const _ContextAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon),
      label: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(label),
      ),
      style: TextButton.styleFrom(
        foregroundColor: foregroundColor,
        alignment: AlignmentDirectional.centerStart,
        minimumSize: const Size(48, 48),
      ),
    ),
  );
}
