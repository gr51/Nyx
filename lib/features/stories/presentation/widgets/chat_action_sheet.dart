// 以图标宫格与快捷短语列表展示写作插入和续写/代写等动作，未满足条件时清晰禁用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import 'chat_resource_catalog.dart';

class ChatActionSheet extends StatefulWidget {
  const ChatActionSheet({
    super.key,
    this.repository,
    this.enabledQuickPhraseIds = const [],
    this.onInsertQuickPhrase,
    this.onOpenQuickPhrases,
    this.onInsertAction,
    this.onInsertDialogue,
    this.onContinue,
    this.onImpersonate,
    this.onAttachImage,
  });

  final ResourceCatalogRepository? repository;
  final List<String> enabledQuickPhraseIds;
  final Future<bool> Function(String)? onInsertQuickPhrase;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback? onInsertAction;
  final VoidCallback? onInsertDialogue;
  final VoidCallback? onContinue;
  final VoidCallback? onImpersonate;
  final VoidCallback? onAttachImage;

  @override
  State<ChatActionSheet> createState() => _ChatActionSheetState();
}

class _ChatActionSheetState extends State<ChatActionSheet> {
  bool _inserting = false;

  Future<void> _insert(String id) async {
    if (_inserting || widget.onInsertQuickPhrase == null) return;
    setState(() => _inserting = true);
    final inserted = await widget.onInsertQuickPhrase!(id);
    if (!mounted) return;
    setState(() => _inserting = false);
    if (inserted) {
      Navigator.of(context).pop();
    } else {
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '短语不可用，请重新读取或检查会话选择',
          'Phrase unavailable. Reload or check session selection.',
        ),
        isError: true,
      );
    }
  }

  void _runAndClose(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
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
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    s.text('快捷动作', 'Quick actions'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1);
                final cols = constraints.maxWidth < 340 || textScale > 1.4
                    ? 2
                    : 3;
                const gap = 8.0;
                final tileWidth =
                    (constraints.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    _ActionGridCard(
                      key: const Key('chat-action-attach-image'),
                      width: tileWidth,
                      icon: Icons.image_outlined,
                      label: s.text('添加图片', 'Add image'),
                      tooltip: s.text('从文件中选择图片', 'Choose an image from files'),
                      onTap: widget.onAttachImage == null ? null
                          : () => _runAndClose(widget.onAttachImage!),
                    ),
                    _ActionGridCard(
                      key: const Key('chat-action-insert-action'),
                      width: tileWidth,
                      icon: Icons.format_italic_rounded,
                      label: s.text('插入动作', 'Insert action'),
                      tooltip: s.text(
                        '在草稿中插入 *动作* 标记',
                        'Insert *action* markers into draft',
                      ),
                      onTap: widget.onInsertAction == null
                          ? null
                          : () => _runAndClose(widget.onInsertAction!),
                    ),
                    _ActionGridCard(
                      key: const Key('chat-action-insert-dialogue'),
                      width: tileWidth,
                      icon: Icons.format_quote_rounded,
                      label: s.text('插入对话', 'Insert dialogue'),
                      tooltip: s.text(
                        '在草稿中插入「对话」引号',
                        'Insert dialogue quotes into draft',
                      ),
                      onTap: widget.onInsertDialogue == null
                          ? null
                          : () => _runAndClose(widget.onInsertDialogue!),
                    ),
                    _ActionGridCard(
                      key: const Key('chat-action-continue'),
                      width: tileWidth,
                      icon: Icons.auto_awesome_outlined,
                      label: s.text('继续生成', 'Continue'),
                      tooltip: s.text(
                        '接续最后一条角色回复末尾继续写作',
                        'Continue writing from the last character reply',
                      ),
                      onTap: widget.onContinue == null
                          ? null
                          : () => _runAndClose(widget.onContinue!),
                    ),
                    _ActionGridCard(
                      key: const Key('chat-action-impersonate'),
                      width: tileWidth,
                      icon: Icons.edit_note_rounded,
                      label: s.text('帮我回复', 'Impersonate'),
                      tooltip: s.text(
                        '以当前人设视角起草回复并填入输入框',
                        'Draft a reply as your current persona',
                      ),
                      onTap: widget.onImpersonate == null
                          ? null
                          : () => _runAndClose(widget.onImpersonate!),
                    ),
                    if (widget.onOpenQuickPhrases != null)
                      _ActionGridCard(
                        key: const Key('chat-action-quick-phrases'),
                        width: tileWidth,
                        icon: Icons.bolt_rounded,
                        label: s.text('快捷短语', 'Quick phrases'),
                        tooltip: s.text(
                          '管理当前会话的快捷短语',
                          'Manage quick phrases for this session',
                        ),
                        onTap: () => _runAndClose(widget.onOpenQuickPhrases!),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),
            ChatResourceCatalog(
              repository: widget.repository,
              builder: (context, catalog) {
                if (catalog == null) return const SizedBox.shrink();
                final actions = [
                  for (final id in widget.enabledQuickPhraseIds)
                    for (final plugin in catalog.quickPhrases)
                      if (plugin.id == id) plugin,
                ];
                if (actions.isEmpty) {
                  if (widget.onOpenQuickPhrases != null) {
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _runAndClose(widget.onOpenQuickPhrases!),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.text(
                                  '尚未启用快捷短语，点此前往选择',
                                  'No quick phrases enabled. Tap to select.',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: nyx.muted,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: nyx.muted,
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: Text(
                      s.text(
                        '未启用快捷短语，可在会话快捷短语中选择',
                        'No quick phrases enabled. Select them in session quick phrases.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.muted,
                      ),
                    ),
                  );
                }
                return Material(
                  color: colors.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: nyx.border.withValues(alpha: 0.8),
                      width: 0.8,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final plugin in actions)
                        ListTile(
                          key: ValueKey(
                            'chat-quick-phrase-action-${plugin.id}',
                          ),
                          leading: const Icon(Icons.bolt_outlined, size: 20),
                          title: Text(
                            plugin.actionName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(s.text('插入当前草稿', 'Insert into draft')),
                          enabled:
                              !_inserting && widget.onInsertQuickPhrase != null,
                          onTap:
                              !_inserting && widget.onInsertQuickPhrase != null
                              ? () => _insert(plugin.id)
                              : null,
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    ),
    ),
    );
  }
}

class _ActionGridCard extends StatelessWidget {
  const _ActionGridCard({
    super.key,
    required this.width,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final double width;
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final enabled = onTap != null;
    final fg = enabled ? nyx.text : nyx.muted.withValues(alpha: 0.42);

    return Tooltip(
      message: tooltip,
      child: Semantics(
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
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 7,
                    children: [
                      Icon(icon, size: 22, color: fg),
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
      ),
    );
  }
}
