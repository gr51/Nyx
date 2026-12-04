// 以“单行 + 当前值”列出当前会话的人设、模型、预设、世界书、正则与外观，低频资源收进“更多资源”，底部放重新开始、统计与搜索；不转发全局管理动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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
    this.onOpenSessionMemory,
    this.onOpenBookmarks,
    this.onOpenCharacterOverrides,
    this.onOpenSampling,
    this.onOpenTables,
    this.onOpenRules,
    this.sessionNoteEnabled = false,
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
  final VoidCallback? onOpenSessionMemory;
  final VoidCallback? onOpenBookmarks;
  final VoidCallback? onOpenCharacterOverrides;
  final VoidCallback? onOpenSampling;
  final VoidCallback? onOpenTables;
  final VoidCallback? onOpenRules;
  final bool sessionNoteEnabled;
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
                      width: 40,
                      height: 40,
                    ),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      foregroundColor: nyx.muted,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                  _DrawerCardGroup(
                    children: [
                      if (onOpenPersona case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-persona'),
                          icon: Icons.face_outlined,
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
                          icon: Icons.group_outlined,
                          title: '群聊成员',
                          trailingValue: groupSummary,
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                      _DrawerEntryTile(
                        tileKey: const Key('current-session-model'),
                        icon: Icons.memory_outlined,
                        title: '模型',
                        trailingValue: modelLabel,
                        trailingNote: followsGlobalModel ? null : '仅此会话',
                        onTap: hasSession && canChangeModel
                            ? _afterClose(context, onOpenModelSettings)
                            : null,
                      ),
                      if (!followsGlobalModel && onUseGlobalModel != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            48,
                            0,
                            14,
                            8,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ActionChip(
                              avatar: Icon(
                                Icons.restart_alt_rounded,
                                size: 15,
                                color: nyx.accent,
                              ),
                              label: const Text(
                                '沿用全局模型',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              labelStyle: theme.textTheme.labelMedium?.copyWith(
                                color: nyx.text,
                                fontWeight: FontWeight.w500,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              side: BorderSide(
                                color: nyx.border.withValues(alpha: 0.8),
                                width: 0.75,
                              ),
                              backgroundColor: nyx.surfaceAlt,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onPressed: hasSession && canChangeModel
                                  ? onUseGlobalModel
                                  : null,
                            ),
                          ),
                        ),
                      if (hasSession) ...[
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-preset'),
                          icon: Icons.auto_fix_high_outlined,
                          title: '预设',
                          trailingValue: presetSummary,
                          onTap: _afterClose(context, onOpenPresets),
                        ),
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-worldbook'),
                          icon: Icons.menu_book_outlined,
                          title: '世界书',
                          trailingValue: worldbookSummary,
                          onTap: _afterClose(context, onOpenLorebooks),
                        ),
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-regex'),
                          icon: Icons.code_rounded,
                          title: '正则',
                          trailingValue: regexSummary,
                          onTap: _afterClose(context, onOpenRegex),
                        ),
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-appearance'),
                          icon: Icons.palette_outlined,
                          title: '外观',
                          trailingValue: nyx.name,
                          onTap: _afterClose(context, onOpenAppearance),
                        ),
                      ],
                    ],
                  ),
                  if (hasSession) ...[
                    const SizedBox(height: 12),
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
                              2,
                              12,
                              2,
                            ),
                            iconColor: nyx.muted,
                            collapsedIconColor: nyx.muted,
                            leading: Icon(
                              Icons.tune_rounded,
                              size: 20,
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
                            subtitle: Text(
                              '书签、记忆、注释、规则、插件与高级参数',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                            children: [
                              if (onOpenBookmarks != null ||
                                  onOpenTables != null ||
                                  onOpenSessionMemory != null ||
                                  onOpenSessionNote != null ||
                                  onOpenRules != null) ...[
                                const _DrawerSubgroupLabel('记忆与规则'),
                                if (onOpenBookmarks case final open?)
                                  _DrawerEntryTile(
                                    icon: Icons.bookmark_border_rounded,
                                    title: '会话书签',
                                    trailingValue: bookmarkSummary,
                                    onTap: _afterClose(context, open),
                                  ),
                                if (onOpenTables case final open?)
                                  _DrawerEntryTile(
                                    tileKey: const Key('current-session-tables'),
                                    icon: Icons.table_chart_outlined,
                                    title: '记忆表格',
                                    onTap: _afterClose(context, open),
                                  ),
                                if (onOpenSessionMemory case final memory?)
                                  _DrawerEntryTile(
                                    tileKey: const Key('current-session-memory'),
                                    icon: Icons.psychology_outlined,
                                    title: '长期记忆',
                                    subtitle: '摘要条目、注入策略与记忆表格',
                                    onTap: _afterClose(context, memory),
                                  ),
                                if (onOpenSessionNote case final note?)
                                  _DrawerEntryTile(
                                    tileKey: const Key('current-session-note'),
                                    icon: Icons.sticky_note_2_outlined,
                                    title: '作者注释',
                                    subtitle: sessionNoteEnabled
                                        ? '仅此会话 · 已启用'
                                        : '按深度注入剧情或文风提示',
                                    onTap: _afterClose(context, note),
                                  ),
                                if (onOpenRules case final open?)
                                  _DrawerEntryTile(
                                    tileKey: const Key('current-session-rules'),
                                    icon: Icons.rule_rounded,
                                    title: '对话规则与变量',
                                    subtitle: '触发条件、状态变量与脚本兼容',
                                    onTap: _afterClose(context, open),
                                  ),
                              ],
                              if (onOpenCharacterOverrides != null ||
                                  onPreviewPrompt != null ||
                                  onOpenSampling != null) ...[
                                const Divider(height: 1, indent: 48),
                                const _DrawerSubgroupLabel('提示词与参数'),
                                if (onOpenCharacterOverrides case final open?)
                                  _DrawerEntryTile(
                                    icon: Icons.badge_outlined,
                                    title: '角色提示词',
                                    onTap: canChangeModel
                                        ? _afterClose(context, open)
                                        : null,
                                  ),
                                if (onPreviewPrompt case final preview?)
                                  _DrawerEntryTile(
                                    icon: Icons.article_outlined,
                                    title: '提示词预览',
                                    onTap: canPreviewPrompt
                                        ? _afterClose(context, preview)
                                        : null,
                                  ),
                                if (onOpenSampling case final open?)
                                  _DrawerEntryTile(
                                    icon: Icons.equalizer_rounded,
                                    title: '会话采样',
                                    subtitle: '温度与高级采样微调',
                                    onTap: canChangeModel
                                        ? _afterClose(context, open)
                                        : null,
                                  ),
                              ],
                              if (canUsePlugins ||
                                  onOpenQuickPhrases != null ||
                                  transferActions != null) ...[
                                const Divider(height: 1, indent: 48),
                                const _DrawerSubgroupLabel('插件与快捷'),
                                if (canUsePlugins)
                                  _DrawerEntryTile(
                                    icon: Icons.extension_outlined,
                                    title: '插件',
                                    onTap: _afterClose(context, onOpenPlugins),
                                  ),
                                if (onOpenQuickPhrases case final open?)
                                  _DrawerEntryTile(
                                    icon: Icons.bolt_outlined,
                                    title: '快捷短语',
                                    trailingValue: quickPhraseSummary,
                                    onTap: _afterClose(context, open),
                                  ),
                                ?transferActions,
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 0.5,
              color: nyx.border.withValues(alpha: 0.6),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final restartButton = onRestart == null
                      ? null
                      : _DrawerFooterAction(
                          key: const Key('current-session-restart'),
                          icon: Icons.add_comment_outlined,
                          label: '重新开始',
                          onPressed: hasSession
                              ? _afterClose(context, onRestart!)
                              : null,
                        );
                  final statsButton = onOpenStats == null
                      ? null
                      : _DrawerFooterAction(
                          key: const Key('current-session-stats'),
                          icon: Icons.insights_outlined,
                          label: '统计',
                          onPressed: hasSession
                              ? _afterClose(context, onOpenStats!)
                              : null,
                        );
                  final searchButton = _DrawerFooterAction(
                    key: const Key('current-session-search'),
                    icon: Icons.search_rounded,
                    label: '会话内搜索',
                    primary: true,
                    onPressed: hasSession
                        ? _afterClose(context, onOpenSearch)
                        : null,
                  );
                  final secondary = <Widget>[
                    ?restartButton,
                    ?statsButton,
                  ];
                  final scaledFont = MediaQuery.textScalerOf(context).scale(14);
                  final stackSecondary =
                      scaledFont > 20 ||
                      (secondary.length == 2 && constraints.maxWidth < 230);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      searchButton,
                      if (secondary.isNotEmpty)
                        if (stackSecondary)
                          ...secondary
                        else
                          Row(
                            spacing: 8,
                            children: [
                              for (final action in secondary)
                                Expanded(child: action),
                            ],
                          ),
                    ],
                  );
                },
              ),
            ),
          ],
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
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final labelWidget = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    if (primary) {
      return FilledButton.tonalIcon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: labelWidget,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: shape,
          textStyle: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: labelWidget,
      style: OutlinedButton.styleFrom(
        backgroundColor: nyx.surface,
        foregroundColor: onPressed != null ? nyx.text : theme.disabledColor,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        side: BorderSide(
          color: nyx.border.withValues(alpha: 0.8),
          width: 0.75,
        ),
        shape: shape,
        textStyle: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _DrawerSubgroupLabel extends StatelessWidget {
  const _DrawerSubgroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 14, 4),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: nyx.muted,
            fontWeight: FontWeight.w600,
          ),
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
    final nyx = context.nyx;
    final isDark = nyx.brightness == Brightness.dark;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (i > 0 && child is _DrawerEntryTile) {
        items.add(
          Divider(
            height: 1,
            indent: 48,
            color: nyx.border.withValues(alpha: 0.45),
          ),
        );
      }
      items.add(child);
    }
    return Material(
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: nyx.border.withValues(alpha: isDark ? 0.65 : 0.75),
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
    );
  }
}

class _DrawerEntryTile extends StatelessWidget {
  const _DrawerEntryTile({
    this.tileKey,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingValue,
    this.trailingNote,
    this.onTap,
  });

  final Key? tileKey;
  final IconData icon;
  final String title;
  final String? subtitle;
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
    final stackMeta =
        MediaQuery.textScalerOf(context).scale(14) > 18 &&
        (trailingValue != null || trailingNote != null);
    final maxValueWidth = (screenWidth * 0.24).clamp(56.0, 120.0);
    final maxNoteWidth = (screenWidth * 0.16).clamp(44.0, 84.0);
    final metaRow = stackMeta
        ? Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (trailingNote != null)
                DecoratedBox(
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
              if (trailingValue != null)
                Text(
                  trailingValue!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: valueColor),
                ),
            ],
          )
        : null;
    final subtitleWidget = subtitle == null && metaRow == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: valueColor),
                ),
              ?metaRow,
            ],
          );
    return ListTile(
      key: tileKey,
      enabled: enabled,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 12, 4),
      visualDensity: VisualDensity.compact,
      leading: Icon(icon, size: 20, color: iconColor),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w500,
          color: enabled ? null : theme.disabledColor,
        ),
      ),
      subtitle: subtitleWidget,
      trailing: stackMeta
          ? Icon(Icons.chevron_right_rounded, size: 18, color: iconColor)
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (trailingNote != null)
                  Tooltip(
                    message: trailingNote!,
                    child: ConstrainedBox(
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
                  ),
                if (trailingValue != null)
                  Tooltip(
                    message: trailingValue!,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxValueWidth),
                      child: Text(
                        trailingValue!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: valueColor,
                        ),
                      ),
                    ),
                  ),
                Icon(Icons.chevron_right_rounded, size: 18, color: iconColor),
              ],
            ),
      onTap: onTap,
    );
  }
}
