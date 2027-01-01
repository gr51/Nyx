// 视觉工坊子组件：定妆照操作面板、画廊卡片、角色卡与任务状态卡。
part of 'session_visual_studio_sheet.dart';

class _PortraitActionSheet extends StatefulWidget {
  const _PortraitActionSheet({
    required this.scheduler,
    required this.sessionId,
    required this.member,
    required this.onPickReferenceImage,
    required this.onStartGenerate,
  });

  final ImageGenerationScheduler scheduler;
  final String sessionId;
  final VisualCastMember member;
  final Future<void> Function(VisualCastMember member) onPickReferenceImage;
  final void Function(VisualCastMember member, String promptText)
  onStartGenerate;

  @override
  State<_PortraitActionSheet> createState() => _PortraitActionSheetState();
}

class _PortraitActionSheetState extends State<_PortraitActionSheet> {
  late final TextEditingController _promptController;

  bool _promptInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_promptInitialized) return;
    final m = widget.member;
    final s = NyxStrings.of(context);
    _promptController = TextEditingController(
      text: m.appearancePrompt.trim().isNotEmpty
          ? s.text(
              '${m.name}，${m.appearancePrompt.trim()}',
              '${m.name}, ${m.appearancePrompt.trim()}',
            )
          : s.text(
              '角色 ${m.name} 的全身立绘定妆照',
              'Full-body character portrait of ${m.name}',
            ),
    );
    _promptInitialized = true;
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return ListenableBuilder(
      listenable: widget.scheduler,
      builder: (context, _) {
        final latest =
            widget.scheduler
                .stateOf(widget.sessionId)
                .memberById(widget.member.id) ??
            widget.member;
        final refBytes = latest.referenceImagePaths.isEmpty
            ? null
            : widget.scheduler.cachedImageBytes(
                latest.referenceImagePaths.first,
              );
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(latest.name, style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 76,
                        height: 96,
                        color: nyx.surfaceAlt,
                        child: refBytes != null
                            ? Image.memory(
                                refBytes,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                cacheWidth: 220,
                                gaplessPlayback: true,
                              )
                            : Icon(
                                Icons.person_outline_rounded,
                                color: nyx.muted,
                                size: 28,
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () =>
                                widget.onPickReferenceImage(latest),
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 16,
                            ),
                            label: Text(
                              latest.hasReferenceImage
                                  ? s.text('更换参考图', 'Replace reference')
                                  : s.text('上传参考图', 'Upload reference'),
                            ),
                          ),
                          if (latest.hasReferenceImage) ...[
                            const SizedBox(height: 6),
                            TextButton.icon(
                              onPressed: () => widget.scheduler
                                  .clearMemberReferenceImages(
                                    sessionId: widget.sessionId,
                                    memberId: latest.id,
                                  ),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                              ),
                              label: Text(s.text('清除参考图', 'Clear reference')),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _promptController,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: s.text('形象描述', 'Appearance description'),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () {
                    final text = _promptController.text.trim();
                    Navigator.pop(context);
                    widget.onStartGenerate(latest, text);
                  },
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text(s.text('开始生成', 'Generate')),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PagerBar extends StatelessWidget {
  const _PagerBar({
    required this.page,
    required this.totalPages,
    required this.onChanged,
  });

  final int page;
  final int totalPages;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _GalleryToolbarButton(
          icon: Icons.chevron_left_rounded,
          tooltip: NyxStrings.tr(context, '上一页', 'Previous page'),
          onTap: page > 0 ? () => onChanged(page - 1) : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            '${page + 1} / $totalPages',
            style: theme.textTheme.labelMedium?.copyWith(color: nyx.muted),
          ),
        ),
        _GalleryToolbarButton(
          icon: Icons.chevron_right_rounded,
          tooltip: NyxStrings.tr(context, '下一页', 'Next page'),
          onTap: page < totalPages - 1 ? () => onChanged(page + 1) : null,
        ),
      ],
    );
  }
}

class _GalleryToolbarButton extends StatelessWidget {
  const _GalleryToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? nyx.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 28,
            child: Icon(
              icon,
              size: 16,
              color: !enabled
                  ? nyx.muted.withValues(alpha: 0.35)
                  : (selected ? nyx.accent : nyx.text),
            ),
          ),
        ),
      ),
    );
  }
}

class _GalleryGridTile extends StatelessWidget {
  const _GalleryGridTile({
    required this.item,
    required this.bytes,
    this.loadFailed = false,
    required this.isStageBg,
    required this.isStageSprite,
    required this.onTap,
    this.compact = false,
  });

  final SessionGeneratedImage item;
  final Uint8List? bytes;
  final bool loadFailed;
  final bool isStageBg;
  final bool isStageSprite;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Material(
      color: nyx.surfaceAlt,
      borderRadius: BorderRadius.circular(compact ? 8 : 14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (bytes != null)
              Image.memory(
                bytes!,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                cacheWidth: compact ? 240 : 420,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: compact ? 20 : 24,
                    color: nyx.muted,
                  ),
                ),
              )
            else if (loadFailed)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      size: compact ? 20 : 24,
                      color: nyx.muted,
                    ),
                    if (!compact)
                      Text(
                        NyxStrings.tr(context, '点击重试', 'Tap to retry'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                  ],
                ),
              )
            else
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            if (isStageBg || isStageSprite)
              Positioned(
                top: compact ? 4 : 6,
                right: compact ? 4 : 6,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 4 : 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: nyx.accent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isStageSprite
                        ? NyxStrings.tr(context, '立绘', 'Sprite')
                        : NyxStrings.tr(context, '背景', 'BG'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: compact ? 10 : null,
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            if (!compact)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.65),
                      ],
                    ),
                  ),
                  child: Text(
                    item.castMemberNames.isNotEmpty
                        ? item.castMemberNames.join(' · ')
                        : item.prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CastMemberCard extends StatelessWidget {
  const _CastMemberCard({
    required this.member,
    required this.previewBytes,
    required this.onEdit,
    required this.onGeneratePortrait,
    this.onUseAsPersona,
    required this.onDelete,
  });

  final VisualCastMember member;
  final Uint8List? previewBytes;
  final VoidCallback onEdit;
  final VoidCallback onGeneratePortrait;
  final VoidCallback? onUseAsPersona;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 60,
                    height: 76,
                    child: previewBytes != null
                        ? Image.memory(
                            previewBytes!,
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            cacheWidth: 180,
                            gaplessPlayback: true,
                          )
                        : ColoredBox(
                            color: nyx.surfaceAlt,
                            child: Icon(
                              Icons.person_outline_rounded,
                              color: nyx.muted,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              member.name,
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            visualCastRoleLabel(member.role, context),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nyx.accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        member.appearancePrompt.isEmpty
                            ? NyxStrings.tr(
                                context,
                                '尚未填写固定外貌特征',
                                'No appearance traits yet',
                              )
                            : member.appearancePrompt,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: NyxStrings.tr(context, '编辑', 'Edit'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                IconButton(
                  tooltip: NyxStrings.of(context).delete,
                  onPressed: onDelete,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onGeneratePortrait,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: Text(
                      NyxStrings.tr(context, '生成形象', 'Generate portrait'),
                    ),
                  ),
                ),
                if (onUseAsPersona != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onUseAsPersona,
                      icon: const Icon(
                        Icons.person_add_alt_1_outlined,
                        size: 16,
                      ),
                      label: Text(
                        NyxStrings.tr(context, '设为人设', 'Use as persona'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskStatusCard extends StatelessWidget {
  const _TaskStatusCard({required this.task, required this.onDismiss});
  final ImageGenerationTask task;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final failed = task.status == ImageGenerationTaskStatus.failed;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: failed
            ? theme.colorScheme.errorContainer.withValues(alpha: 0.4)
            : nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            if (failed)
              Icon(Icons.error_outline_rounded, color: theme.colorScheme.error)
            else
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failed
                        ? (task.errorMessage ??
                              NyxStrings.tr(context, '生成失败', 'Generation failed'))
                        : (task.status == ImageGenerationTaskStatus.queued
                              ? NyxStrings.tr(
                                  context,
                                  '排队等待生图…',
                                  'Queued for image generation…',
                                )
                              : NyxStrings.tr(
                                  context,
                                  '正在后台并行生图…',
                                  'Generating images in the background…',
                                )),
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    task.prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (failed)
              IconButton(
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

class _GalleryImageCard extends StatelessWidget {
  const _GalleryImageCard({
    required this.item,
    required this.bytes,
    this.loadFailed = false,
    this.onRetryLoad,
    required this.members,
    required this.isStageBg,
    required this.isStageSprite,
    required this.onSetStageBg,
    required this.onSetStageSprite,
    required this.onBindToMember,
    required this.onBindAsNewMember,
    required this.onDelete,
  });

  final SessionGeneratedImage item;
  final Uint8List? bytes;
  final bool loadFailed;
  final VoidCallback? onRetryLoad;
  final List<VisualCastMember> members;
  final bool isStageBg;
  final bool isStageSprite;
  final VoidCallback onSetStageBg;
  final VoidCallback onSetStageSprite;
  final ValueChanged<String> onBindToMember;
  final VoidCallback onBindAsNewMember;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: SizedBox(
              height: 240,
              child: bytes != null
                  ? Image.memory(
                      bytes!,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      cacheWidth: 720,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: nyx.surfaceAlt,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              Icon(
                                Icons.broken_image_outlined,
                                size: 24,
                                color: nyx.muted,
                              ),
                              Text(
                                NyxStrings.tr(context, '图片文件已损坏', 'Image file is corrupted'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: nyx.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : loadFailed
                  ? Material(
                      color: nyx.surfaceAlt,
                      child: InkWell(
                        onTap: onRetryLoad,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              Icon(
                                Icons.broken_image_outlined,
                                size: 24,
                                color: nyx.muted,
                              ),
                              Text(
                                NyxStrings.tr(
                                  context,
                                  '图片加载失败，点击重试',
                                  'Image unavailable, tap to retry',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: nyx.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ColoredBox(
                      color: nyx.surfaceAlt,
                      child: const Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                if (item.castMemberNames.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    NyxStrings.tr(
                      context,
                      '入画角色：${item.castMemberNames.join('、')}',
                      'Cast: ${item.castMemberNames.join(', ')}',
                    ),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: isStageSprite
                          ? Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: nyx.accent,
                            )
                          : null,
                      backgroundColor: isStageSprite
                          ? nyx.accent.withValues(alpha: 0.14)
                          : null,
                      side: isStageSprite
                          ? BorderSide(color: nyx.accent.withValues(alpha: 0.45))
                          : null,
                      label: Text(
                        isStageSprite
                            ? NyxStrings.tr(context, '当前立绘', 'Current sprite')
                            : NyxStrings.tr(context, '设为立绘', 'Set as sprite'),
                        style: isStageSprite
                            ? TextStyle(
                                color: nyx.accent,
                                fontWeight: FontWeight.w600,
                              )
                            : null,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: onSetStageSprite,
                    ),
                    ActionChip(
                      avatar: isStageBg
                          ? Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: nyx.accent,
                            )
                          : null,
                      backgroundColor: isStageBg
                          ? nyx.accent.withValues(alpha: 0.14)
                          : null,
                      side: isStageBg
                          ? BorderSide(color: nyx.accent.withValues(alpha: 0.45))
                          : null,
                      label: Text(
                        isStageBg
                            ? NyxStrings.tr(context, '当前背景', 'Current BG')
                            : NyxStrings.tr(context, '设为背景', 'Set as BG'),
                        style: isStageBg
                            ? TextStyle(
                                color: nyx.accent,
                                fontWeight: FontWeight.w600,
                              )
                            : null,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: onSetStageBg,
                    ),
                    ActionChip(
                      label: Text(
                        NyxStrings.tr(context, '锁为角色形象', 'Lock to cast'),
                      ),
                      tooltip: NyxStrings.tr(
                        context,
                        '锁定为角色固定形象',
                        'Lock as character reference',
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        if (members.isEmpty) {
                          onBindAsNewMember();
                          return;
                        }
                        final value = await showNyxActionSheet<String>(
                          context: context,
                          title: NyxStrings.tr(
                            context,
                            '锁定为角色固定形象',
                            'Lock as character reference',
                          ),
                          actions: [
                            for (final m in members)
                              NyxSheetAction(
                                value: m.id,
                                label: NyxStrings.tr(
                                  context,
                                  '锁为「${m.name}」的参考图',
                                  'Lock as "${m.name}" reference',
                                ),
                                icon: Icons.person_outline_rounded,
                              ),
                            NyxSheetAction(
                              value: '__new__',
                              label: NyxStrings.tr(
                                context,
                                '新建角色并绑定此定妆照…',
                                'Create character & bind portrait…',
                              ),
                              icon: Icons.person_add_outlined,
                            ),
                          ],
                        );
                        if (value == null || !context.mounted) return;
                        if (value == '__new__') {
                          onBindAsNewMember();
                        } else {
                          onBindToMember(value);
                        }
                      },
                    ),
                    IconButton(
                      tooltip: NyxStrings.tr(context, '删除图片', 'Delete image'),
                      visualDensity: VisualDensity.compact,
                      onPressed: onDelete,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String visualCastRoleLabel(VisualCastRole role, BuildContext context) => switch (role) {
  VisualCastRole.protagonist => NyxStrings.tr(context, '主角（我）', 'Protagonist (Me)'),
  VisualCastRole.character => NyxStrings.tr(context, '主角色', 'Main Character'),
  VisualCastRole.npc => NyxStrings.tr(context, '出场角色 / NPC', 'Cast Member / NPC'),
};

final class _CastMemberDraft {
  const _CastMemberDraft({
    required this.name,
    required this.aliases,
    required this.role,
    required this.appearancePrompt,
  });
  final String name;
  final List<String> aliases;
  final VisualCastRole role;
  final String appearancePrompt;
}

class _CastMemberDialog extends StatefulWidget {
  const _CastMemberDialog({this.existing});
  final VisualCastMember? existing;

  @override
  State<_CastMemberDialog> createState() => _CastMemberDialogState();
}

class _CastMemberDialogState extends State<_CastMemberDialog> {
  late final TextEditingController _name;
  late final TextEditingController _aliases;
  late final TextEditingController _appearance;
  late VisualCastRole _role;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _aliases = TextEditingController(
      text: widget.existing?.aliases.join('、') ?? '',
    );
    _appearance = TextEditingController(
      text: widget.existing?.appearancePrompt ?? '',
    );
    _role = widget.existing?.role ?? VisualCastRole.npc;
  }

  @override
  void dispose() {
    _name.dispose();
    _aliases.dispose();
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? s.text('添加角色形象', 'Add Character Profile')
            : s.text('编辑角色形象', 'Edit Character Profile'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: s.text('角色名称', 'Character name'),
              ),
            ),
            const SizedBox(height: 12),
            NyxSelectField<VisualCastRole>(
              label: s.text('身份', 'Role'),
              value: _role,
              options: [
                for (final r in VisualCastRole.values)
                  NyxSelectOption<VisualCastRole>(
                    value: r,
                    label: visualCastRoleLabel(r, context),
                  ),
              ],
              onChanged: (v) => setState(() => _role = v),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _aliases,
              decoration: InputDecoration(
                labelText: s.text('别名', 'Aliases'),
                hintText: s.text('例如：阿璃、搭档', 'e.g. Ali, Partner'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _appearance,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: s.text('固定外貌特征', 'Fixed appearance'),
                hintText: s.text(
                  '发色发型、瞳色、衣着、配饰、气质',
                  'Hair, eyes, outfit, accessories, vibe',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            final aliases = _aliases.text
                .split(RegExp(r'[、,，\s]+'))
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            Navigator.pop(
              context,
              _CastMemberDraft(
                name: name,
                aliases: aliases,
                role: _role,
                appearancePrompt: _appearance.text.trim(),
              ),
            );
          },
          child: Text(s.save),
        ),
      ],
    );
  }
}

class _CandidateReviewCard extends StatelessWidget {
  const _CandidateReviewCard({
    required this.candidate,
    required this.scheduler,
    required this.onAdopt,
    required this.onDiscard,
  });

  final ImageGenerationCandidate candidate;
  final ImageGenerationScheduler scheduler;
  final VoidCallback onAdopt;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final bytes = scheduler.cachedImageBytes(candidate.imagePath);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: nyx.accent.withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 84,
                height: 84,
                child: bytes != null
                    ? Image.memory(bytes, fit: BoxFit.cover)
                    : ColoredBox(
                        color: nyx.surface,
                        child: const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _MetaChip(label: candidate.kind.label),
                      _MetaChip(label: 'seed ${candidate.seed}'),
                      if (candidate.modelId.isNotEmpty)
                        _MetaChip(label: candidate.modelId),
                      if (candidate.referenceHashes.isNotEmpty)
                        _MetaChip(
                          label: 'ref ${candidate.referenceHashes.length}',
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    candidate.prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: onAdopt,
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: Text(s.text('采用', 'Adopt')),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: onDiscard,
                        child: Text(s.text('放弃', 'Discard')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(color: nyx.muted),
        ),
      ),
    );
  }
}
