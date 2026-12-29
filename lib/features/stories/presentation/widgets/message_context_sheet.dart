// 以紧凑图标宫格与引文预览卡展示消息操作底部面板，未接入动作明确禁用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

/// A message action menu. Unwired actions remain visibly disabled.
class MessageContextSheet extends StatelessWidget {
  const MessageContextSheet({
    super.key,
    this.preview,
    this.onCopy,
    this.onResend,
    this.onEdit,
    this.onHide,
    this.onFold,
    this.onDelete,
    this.onRegenerate,
    this.onRegenerateWithGuidance,
    this.onContinue,
    this.onDeleteReply,
    this.onBookmark,
    this.onFork,
    this.onSelectToHere,
    this.onSpeak,
    this.onSpeakAll,
    this.onStopSpeaking,
    this.onTranslate,
    this.onGenerateImage,
    this.bookmarked = false,
    this.isFolded = false,
    this.isHidden = false,
  });

  final String? preview;
  final VoidCallback? onCopy;
  final VoidCallback? onResend;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onDelete;
  final VoidCallback? onRegenerate;
  final VoidCallback? onRegenerateWithGuidance;
  final VoidCallback? onContinue;
  final VoidCallback? onDeleteReply;
  final VoidCallback? onBookmark;
  final VoidCallback? onFork;
  final VoidCallback? onSelectToHere;
  final VoidCallback? onSpeak;
  final VoidCallback? onSpeakAll;

  /// 仅在正在朗读时提供。
  final VoidCallback? onStopSpeaking;
  final VoidCallback? onTranslate;
  final VoidCallback? onGenerateImage;
  final bool bookmarked;
  final bool isFolded;
  final bool isHidden;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final items =
        <({IconData icon, String label, VoidCallback? onTap, bool danger})>[
          (
            icon: Icons.copy_rounded,
            label: s.text('复制', 'Copy'),
            onTap: onCopy,
            danger: false,
          ),
          if (onStopSpeaking != null)
            (
              icon: Icons.stop_circle_outlined,
              label: s.text('停止朗读', 'Stop'),
              onTap: onStopSpeaking,
              danger: false,
            ),
          if (onSpeak != null)
            (
              icon: Icons.volume_up_outlined,
              label: s.text('朗读', 'Speak'),
              onTap: onSpeak,
              danger: false,
            ),
          if (onSpeakAll != null)
            (
              icon: Icons.record_voice_over_outlined,
              label: s.text('朗读全部', 'Speak all'),
              onTap: onSpeakAll,
              danger: false,
            ),
          if (onResend != null)
            (
              icon: Icons.send_rounded,
              label: s.text('重发', 'Resend'),
              onTap: onResend,
              danger: false,
            ),
          if (onTranslate != null)
            (
              icon: Icons.translate_rounded,
              label: s.text('翻译', 'Translate'),
              onTap: onTranslate,
              danger: false,
            ),
          if (onGenerateImage != null)
            (
              icon: Icons.image_outlined,
              label: s.text('生成配图', 'Generate image'),
              onTap: onGenerateImage,
              danger: false,
            ),
          (
            icon: Icons.edit_outlined,
            label: s.text('编辑', 'Edit'),
            onTap: onEdit,
            danger: false,
          ),
          (
            icon: Icons.visibility_off_outlined,
            label: isHidden
                ? s.text('恢复显示', 'Show')
                : s.text('隐藏', 'Hide'),
            onTap: onHide ?? onFold,
            danger: false,
          ),
          if (onContinue != null)
            (
              icon: Icons.auto_awesome_outlined,
              label: s.text('继续生成', 'Continue'),
              onTap: onContinue,
              danger: false,
            ),
          if (onRegenerate != null)
            (
              icon: Icons.refresh_rounded,
              label: s.text('重新生成', 'Regenerate'),
              onTap: onRegenerate,
              danger: false,
            ),
          if (onRegenerateWithGuidance != null)
            (
              icon: Icons.edit_note_rounded,
              label: s.text('带意见重写', 'Rewrite with note'),
              onTap: onRegenerateWithGuidance,
              danger: false,
            ),
          if (onBookmark != null)
            (
              icon: bookmarked
                  ? Icons.bookmark_remove_outlined
                  : Icons.bookmark_add_outlined,
              label: bookmarked
                  ? s.text('移除书签', 'Remove bookmark')
                  : s.text('添加书签', 'Bookmark'),
              onTap: onBookmark,
              danger: false,
            ),
          if (onFork != null)
            (
              icon: Icons.call_split,
              label: s.text('创建分支', 'Fork'),
              onTap: onFork,
              danger: false,
            ),
          if (onSelectToHere != null)
            (
              icon: Icons.checklist_rounded,
              label: s.text('多选消息', 'Multi-select'),
              onTap: onSelectToHere,
              danger: false,
            ),
          if (onDeleteReply != null)
            (
              icon: Icons.remove_circle_outline_rounded,
              label: s.text('删除当前版本', 'Delete variant'),
              onTap: onDeleteReply,
              danger: true,
            ),
          (
            icon: Icons.delete_outline_rounded,
            label: s.delete,
            onTap: onDelete,
            danger: true,
          ),
        ];

    final primaryItems = items.where((item) => !item.danger).toList();
    final dangerItems = items.where((item) => item.danger).toList();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (preview != null && preview!.trim().isNotEmpty) ...[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.75),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        preview!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                LayoutBuilder(
                  builder: (context, constraints) {
                    final textScale = MediaQuery.textScalerOf(context).scale(1);
                    final cols = constraints.maxWidth < 340 || textScale > 1.4
                        ? 2
                        : 4;
                    const gap = 8.0;
                    final tileWidth =
                        (constraints.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final item in primaryItems)
                          _ContextGridTile(
                            width: tileWidth,
                            icon: item.icon,
                            label: item.label,
                            onPressed: item.onTap,
                          ),
                      ],
                    );
                  },
                ),
                if (dangerItems.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Divider(
                      height: 1,
                      color: nyx.border.withValues(alpha: 0.6),
                    ),
                  ),
                  Row(
                    spacing: 8,
                    children: [
                      for (final item in dangerItems)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: item.onTap,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: colors.error,
                              side: BorderSide(
                                color: colors.error.withValues(alpha: 0.35),
                                width: 0.8,
                              ),
                              backgroundColor: colors.error.withValues(
                                alpha: 0.05,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: Icon(item.icon, size: 18),
                            label: Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextGridTile extends StatelessWidget {
  const _ContextGridTile({
    required this.width,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final double width;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final enabled = onPressed != null;
    final fg = !enabled ? nyx.muted.withValues(alpha: 0.42) : nyx.text;

    return Semantics(
      button: true,
      enabled: enabled,
      child: SizedBox(
        width: width,
        child: Material(
          color: enabled
              ? colors.surfaceContainerLow
              : colors.surfaceContainerLow.withValues(alpha: 0.48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: nyx.border.withValues(alpha: enabled ? 0.85 : 0.45),
              width: 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 70),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 11,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 6,
                  children: [
                    Icon(icon, size: 21, color: fg),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
