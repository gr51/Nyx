// 以顶部 3×2 高频快捷网格与精简分组展示当前会话配置，作者注释、记忆表格、规则与低频参数收进“更多资源”，底部单行放重新开始与统计；不转发全局管理动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/theme/nyx_icons.dart';

class CurrentSessionDrawer extends StatelessWidget {
  const CurrentSessionDrawer({
    super.key,
    required this.onOpenAppearance,
    required this.onOpenModelSettings,
    required this.onOpenPresets,
    required this.onOpenPlugins,
    this.onOpenQuickPhrases,
    required this.onOpenLorebooks,
    required this.onOpenRegex,
    required this.onOpenSearch,
    this.onRestart,
    this.onOpenStats,
    this.onClose,
    this.onNavigateAfterClose,
    this.onUseGlobalModel,
    this.onOpenPersona,
    this.onOpenGroup,
    this.groupSummary = '添加群聊成员',
    this.onOpenSessionNote,
    this.onOpenStoryScript,
    this.onOpenSessionMemory,
    this.onOpenVisualStudio,
    this.autoGenerateImages = false,
    this.onToggleAutoGenerateImages,
    this.onOpenBookmarks,
    this.onOpenCharacterOverrides,
    this.onOpenSampling,
    this.onOpenTables,
    this.onOpenRules,
    this.sessionNoteEnabled = false,
    this.storyScriptSummary = '未启用',
    this.personaLabel = '未设置人设',
    this.followsDefaultPersona = true,
    this.modelLabel = '未选择模型',
    this.followsGlobalModel = true,
    this.hasSession = true,
    this.canChangeModel = true,
    this.canUsePlugins = true,
    this.onPreviewPrompt,
    this.canPreviewPrompt = false,
    this.presetSummary,
    this.worldbookSummary,
    this.regexSummary,
    this.quickPhraseSummary,
    this.bookmarkSummary,
    this.transferActions,
  });

  final VoidCallback onOpenAppearance;
  final VoidCallback onOpenModelSettings;
  final VoidCallback onOpenPresets;
  final VoidCallback onOpenPlugins;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback onOpenLorebooks;
  final VoidCallback onOpenRegex;
  final VoidCallback onOpenSearch;

  /// 以当前角色开始新会话；为空时不显示。
  final VoidCallback? onRestart;

  /// 打开当前会话的只读统计；为空时不显示。
  final VoidCallback? onOpenStats;
  final VoidCallback? onClose;
  final ValueChanged<VoidCallback>? onNavigateAfterClose;
  final VoidCallback? onUseGlobalModel;

  /// Null where personas are not available; the entry is then hidden.
  final VoidCallback? onOpenPersona;
  final VoidCallback? onOpenGroup;
  final String groupSummary;
  final VoidCallback? onOpenSessionNote;
  final VoidCallback? onOpenStoryScript;
  final VoidCallback? onOpenSessionMemory;
  final VoidCallback? onOpenVisualStudio;
  final bool autoGenerateImages;
  final ValueChanged<bool>? onToggleAutoGenerateImages;
  final VoidCallback? onOpenBookmarks;
  final VoidCallback? onOpenCharacterOverrides;
  final VoidCallback? onOpenSampling;
  final VoidCallback? onOpenTables;
  final VoidCallback? onOpenRules;
  final bool sessionNoteEnabled;
  final String storyScriptSummary;
  final String personaLabel;
  final bool followsDefaultPersona;
  final String modelLabel;
  final bool followsGlobalModel;
  final bool hasSession;
  final bool canChangeModel;
  final bool canUsePlugins;
  final VoidCallback? onPreviewPrompt;
  final bool canPreviewPrompt;
  final String? presetSummary;
  final String? worldbookSummary;
  final String? regexSummary;
  final String? quickPhraseSummary;
  final String? bookmarkSummary;
  final Widget? transferActions;

  void _close(BuildContext context) {
    if (onClose case final close?) {
      close();
    } else {
      Scaffold.maybeOf(context)?.closeEndDrawer();
    }
  }

  VoidCallback _afterClose(BuildContext context, VoidCallback action) => () {
    if (onNavigateAfterClose case final navigate?) {
      navigate(action);
    } else {
      _close(context);
      action();
    }
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final hasSecondaryActions = onRestart != null || onOpenStats != null;
    final quickGridTiles = <Widget>[
      _QuickGridTile(
        tileKey: const Key('current-session-model'),
        icon: NyxIcons.models,
        label: '模型',
        value: modelLabel,
        highlight: !followsGlobalModel,
        onTap: hasSession && canChangeModel
            ? _afterClose(context, onOpenModelSettings)
            : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-preset'),
        icon: NyxIcons.presets,
        label: '预设',
        value: presetSummary ?? '沿用全局',
        onTap: hasSession ? _afterClose(context, onOpenPresets) : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-worldbook'),
        icon: NyxIcons.worldbook,
        label: '世界书',
        value: worldbookSummary ?? '未启用',
        onTap: hasSession ? _afterClose(context, onOpenLorebooks) : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-appearance'),
        icon: NyxIcons.appearance,
        label: '外观',
        value: nyx.name,
        onTap: hasSession ? _afterClose(context, onOpenAppearance) : null,
      ),
      if (onOpenSessionMemory case final memory?)
        _QuickGridTile(
          tileKey: const Key('current-session-memory'),
          icon: NyxIcons.memory,
          label: '长期记忆',
          value: '摘要与表格',
          onTap: hasSession ? _afterClose(context, memory) : null,
        )
      else
        _QuickGridTile(
          tileKey: const Key('current-session-regex'),
          icon: NyxIcons.regex,
          label: '正则',
          value: regexSummary ?? '未启用',
          onTap: hasSession ? _afterClose(context, onOpenRegex) : null,
        ),
      _QuickGridTile(
        tileKey: const Key('current-session-search'),
        icon: NyxIcons.search,
        label: '会话搜索',
        value: '查找记录',
        onTap: hasSession ? _afterClose(context, onOpenSearch) : null,
      ),
    ];

    final hasMoreItems =
        onOpenSessionNote != null ||
        onOpenStoryScript != null ||
        onOpenTables != null ||
        onOpenRules != null ||
        onOpenCharacterOverrides != null ||
        onPreviewPrompt != null ||
        onOpenSampling != null ||
        canUsePlugins ||
        transferActions != null;

    return Drawer(
      width: (MediaQuery.sizeOf(context).width * 0.86).clamp(0.0, 360.0),
      backgroundColor: nyx.bg,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(18, 6, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        '当前会话',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: nyx.text,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      foregroundColor: nyx.muted,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _close(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.5,
              color: nyx.border.withValues(alpha: 0.6),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                children: [
                  if (!hasSession) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: nyx.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: nyx.border.withValues(alpha: 0.75),
                          width: 0.75,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 17,
                            color: nyx.muted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '未选择会话 · 请先打开历史对话或选择角色',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 8.0;
                      final cols = constraints.maxWidth >= 240 ? 3 : 2;
                      final tileWidth =
                          (constraints.maxWidth - gap * (cols - 1)) / cols;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final tile in quickGridTiles)
                            SizedBox(width: tileWidth, child: tile),
                        ],
                      );
                    },
                  ),
                  if (!followsGlobalModel && onUseGlobalModel != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: nyx.accent.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: nyx.accent.withValues(alpha: 0.25),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            NyxIcons.models,
                            size: 15,
                            color: nyx.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '仅此会话使用独立模型',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.text,
                              ),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                            onPressed: hasSession && canChangeModel
                                ? onUseGlobalModel
                                : null,
                            child: const Text('沿用全局模型'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _DrawerCardGroup(
                    children: [
                      if (onOpenPersona case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-persona'),
                          icon: NyxIcons.personas,
                          title: '人设',
                          trailingValue: personaLabel,
                          trailingNote: followsDefaultPersona ? null : '仅此会话',
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                      if (onOpenGroup case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-group'),
                          icon: NyxIcons.group,
                          title: '群聊成员',
                          trailingValue: groupSummary,
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                      if (hasSession && onOpenVisualStudio != null)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-visual-studio'),
                          icon: Icons.image_outlined,
                          title: '角色形象',
                          onTap: _afterClose(context, onOpenVisualStudio!),
                        ),
                      if (hasSession && onToggleAutoGenerateImages != null)
                        ListTile(
                          key: const Key('current-session-auto-image-toggle'),
                          dense: true,
                          contentPadding: const EdgeInsetsDirectional.fromSTEB(
                            14,
                            2,
                            10,
                            2,
                          ),
                          visualDensity: VisualDensity.compact,
                          leading: Icon(
                            Icons.auto_awesome_outlined,
                            size: 19,
                            color: context.nyx.muted,
                          ),
                          title: Text(
                            '自动生成配图',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: context.nyx.text,
                                ),
                          ),
                          trailing: Transform.scale(
                            scale: 0.85,
                            alignment: AlignmentDirectional.centerEnd,
                            child: Switch.adaptive(
                              value: autoGenerateImages,
                              onChanged: onToggleAutoGenerateImages,
                            ),
                          ),
                          onTap: () =>
                              onToggleAutoGenerateImages!(!autoGenerateImages),
                        ),
                      if (hasSession && onOpenSessionMemory != null)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-regex'),
                          icon: NyxIcons.regex,
                          title: '正则',
                          trailingValue: regexSummary,
                          onTap: _afterClose(context, onOpenRegex),
                        ),
                      if (hasSession && onOpenQuickPhrases != null)
                        _DrawerEntryTile(
                          icon: NyxIcons.quickPhrases,
                          title: '快捷短语',
                          trailingValue: quickPhraseSummary,
                          onTap: _afterClose(context, onOpenQuickPhrases!),
                        ),
                      if (hasSession && onOpenBookmarks != null)
                        _DrawerEntryTile(
                          icon: NyxIcons.bookmarks,
                          title: '会话书签',
                          trailingValue: bookmarkSummary,
                          onTap: _afterClose(context, onOpenBookmarks!),
                        ),
                    ],
                  ),
                  if (hasSession && hasMoreItems) ...[
                    const SizedBox(height: 10),
                    _DrawerCardGroup(
                      children: [
                        Theme(
                          data: theme.copyWith(
                            dividerColor: Colors.transparent,
                          ),
                          child: ExpansionTile(
                            key: const Key('current-session-more-resources'),
                            tilePadding: const EdgeInsetsDirectional.fromSTEB(
                              14,
                              0,
                              12,
                              0,
                            ),
                            visualDensity: VisualDensity.compact,
                            iconColor: nyx.muted,
                            collapsedIconColor: nyx.muted,
                            leading: Icon(
                              NyxIcons.moreResources,
                              size: 19,
                              color: nyx.muted,
                            ),
                            title: Text(
                              '更多资源',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: nyx.text,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            children: [
                              if (onOpenSessionNote case final note?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-session-note'),
                                  icon: NyxIcons.notes,
                                  title: '作者注释',
                                  trailingValue:
                                      sessionNoteEnabled ? '已启用' : '未启用',
                                  onTap: _afterClose(context, note),
                                ),
                              if (onOpenStoryScript case final script?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-story-script'),
                                  icon: NyxIcons.storyScript,
                                  title: '剧情剧本',
                                  trailingValue: storyScriptSummary,
                                  onTap: _afterClose(context, script),
                                ),
                              if (onOpenRules case final open?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-session-rules'),
                                  icon: NyxIcons.rules,
                                  title: '对话规则与变量',
                                  onTap: _afterClose(context, open),
                                ),
                              if (onOpenSampling case final open?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.sampling,
                                  title: '会话采样',
                                  onTap: canChangeModel
                                      ? _afterClose(context, open)
                                      : null,
                                ),
                              if (onOpenCharacterOverrides case final open?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.characterOverrides,
                                  title: '角色提示词',
                                  onTap: canChangeModel
                                      ? _afterClose(context, open)
                                      : null,
                                ),
                              if (onPreviewPrompt case final preview?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.promptPreview,
                                  title: '提示词预览',
                                  onTap: canPreviewPrompt
                                      ? _afterClose(context, preview)
                                      : null,
                                ),
                              if (canUsePlugins)
                                _DrawerEntryTile(
                                  icon: NyxIcons.plugins,
                                  title: '插件',
                                  onTap: _afterClose(context, onOpenPlugins),
                                ),
                              ?transferActions,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (hasSecondaryActions) ...[
              Divider(
                height: 1,
                thickness: 0.5,
                color: nyx.border.withValues(alpha: 0.6),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Row(
                  spacing: 8,
                  children: [
                    if (onRestart case final restart?)
                      Expanded(
                        child: _DrawerFooterAction(
                          key: const Key('current-session-restart'),
                          icon: NyxIcons.restart,
                          label: '重新开始',
                          onPressed: hasSession
                              ? _afterClose(context, restart)
                              : null,
                        ),
                      ),
                    if (onOpenStats case final stats?)
                      Expanded(
                        child: _DrawerFooterAction(
                          key: const Key('current-session-stats'),
                          icon: NyxIcons.stats,
                          label: '统计',
                          onPressed: hasSession
                              ? _afterClose(context, stats)
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickGridTile extends StatelessWidget {
  const _QuickGridTile({
    this.tileKey,
    required this.icon,
    required this.label,
    required this.value,
    this.highlight = false,
    this.onTap,
  });

  final Key? tileKey;
  final IconData icon;
  final String label;
  final String value;
  final bool highlight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final isDark = theme.brightness == Brightness.dark;
    final enabled = onTap != null;
    final accent = highlight ? nyx.accent : nyx.text;
    return Material(
      key: tileKey,
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: highlight
              ? nyx.accent.withValues(alpha: 0.5)
              : nyx.border.withValues(alpha: isDark ? 0.75 : 0.85),
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: highlight
                            ? nyx.accent.withValues(alpha: 0.12)
                            : nyx.surfaceAlt,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        icon,
                        size: 16,
                        color: enabled ? accent : theme.disabledColor,
                      ),
                    ),
                    const Spacer(),
                    if (highlight)
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: nyx.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: enabled ? nyx.text : theme.disabledColor,
                      ),
                    ),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: enabled ? nyx.muted : theme.disabledColor,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
  }
}

class _DrawerFooterAction extends StatelessWidget {
  const _DrawerFooterAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        backgroundColor: nyx.surface,
        foregroundColor: onPressed != null ? nyx.text : theme.disabledColor,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        side: BorderSide(
          color: nyx.border.withValues(alpha: 0.65),
          width: 0.75,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _DrawerCardGroup extends StatelessWidget {
  const _DrawerCardGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final nyx = context.nyx;
    final isDark = nyx.brightness == Brightness.dark;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (i > 0 && child is _DrawerEntryTile) {
        items.add(
          Divider(
            height: 1,
            indent: 46,
            color: nyx.border.withValues(alpha: 0.42),
          ),
        );
      }
      items.add(child);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: nyx.text.withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Material(
        color: nyx.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: nyx.border.withValues(alpha: isDark ? 0.65 : 0.6),
            width: 0.75,
          ),
        ),
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: items,
        ),
      ),
    );
  }
}

class _DrawerEntryTile extends StatelessWidget {
  const _DrawerEntryTile({
    this.tileKey,
    required this.icon,
    required this.title,
    this.trailingValue,
    this.trailingNote,
    this.onTap,
  });

  final Key? tileKey;
  final IconData icon;
  final String title;
  final String? trailingValue;

  /// 当前值之后的范围说明，例如“仅此会话”。
  final String? trailingNote;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final enabled = onTap != null;
    final iconColor = enabled ? nyx.muted : theme.disabledColor;
    final noteColor = enabled ? nyx.accent : theme.disabledColor;
    final valueColor = enabled ? nyx.muted : theme.disabledColor;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxValueWidth = (screenWidth * 0.24).clamp(56.0, 120.0);
    final maxNoteWidth = (screenWidth * 0.16).clamp(44.0, 84.0);
    return ListTile(
      key: tileKey,
      enabled: enabled,
      dense: true,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 2, 10, 2),
      visualDensity: VisualDensity.compact,
      leading: Icon(icon, size: 19, color: iconColor),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: enabled ? nyx.text : theme.disabledColor,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (trailingNote != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxNoteWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: noteColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    trailingNote!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: noteColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          if (trailingValue != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxValueWidth),
              child: Text(
                trailingValue!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: valueColor),
              ),
            ),
          Icon(Icons.chevron_right_rounded, size: 17, color: iconColor),
        ],
      ),
      onTap: onTap,
    );
  }
}
