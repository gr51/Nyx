// 以顶部 3×2 高频快捷网格与精简分组展示当前会话配置，作者注释、记忆表格、规则与低频参数收进“更多资源”，底部单行放重新开始与统计；不转发全局管理动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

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
    this.groupSummary,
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
    this.storyScriptSummary,
    this.personaLabel,
    this.followsDefaultPersona = true,
    this.modelLabel,
    this.followsGlobalModel = true,
    this.thinkingModeOverride,
    this.onThinkingModeChanged,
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
  final String? groupSummary;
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
  final String? storyScriptSummary;
  final String? personaLabel;
  final bool followsDefaultPersona;
  final String? modelLabel;
  final bool followsGlobalModel;
  final ThinkingMode? thinkingModeOverride;
  final ValueChanged<ThinkingMode?>? onThinkingModeChanged;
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final resolvedGroupSummary =
        groupSummary ?? s.text('添加群聊成员', 'Add group members');
    final resolvedStoryScriptSummary =
        storyScriptSummary ?? s.text('未启用', 'Off');
    final resolvedPersonaLabel =
        personaLabel ?? s.text('未设置人设', 'No persona');
    final resolvedModelLabel = modelLabel ?? s.text('未选择模型', 'No model');
    final hasSecondaryActions = onRestart != null || onOpenStats != null;
    final quickGridTiles = <Widget>[
      _QuickGridTile(
        tileKey: const Key('current-session-model'),
        icon: NyxIcons.models,
        label: s.text('模型', 'Model'),
        value: resolvedModelLabel,
        highlight: !followsGlobalModel,
        onTap: hasSession && canChangeModel
            ? _afterClose(context, onOpenModelSettings)
            : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-preset'),
        icon: NyxIcons.presets,
        label: s.text('预设', 'Preset'),
        value: presetSummary ?? s.text('沿用全局', 'Global'),
        onTap: hasSession ? _afterClose(context, onOpenPresets) : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-worldbook'),
        icon: NyxIcons.worldbook,
        label: s.text('世界书', 'Worldbook'),
        value: worldbookSummary ?? s.text('未启用', 'Off'),
        onTap: hasSession ? _afterClose(context, onOpenLorebooks) : null,
      ),
      _QuickGridTile(
        tileKey: const Key('current-session-appearance'),
        icon: NyxIcons.appearance,
        label: s.text('外观', 'Appearance'),
        value: nyx.name,
        onTap: hasSession ? _afterClose(context, onOpenAppearance) : null,
      ),
      if (onOpenSessionMemory case final memory?)
        _QuickGridTile(
          tileKey: const Key('current-session-memory'),
          icon: NyxIcons.memory,
          label: s.text('长期记忆', 'Memory'),
          value: s.text('摘要与表格', 'Notes & tables'),
          onTap: hasSession ? _afterClose(context, memory) : null,
        )
      else
        _QuickGridTile(
          tileKey: const Key('current-session-regex'),
          icon: NyxIcons.regex,
          label: s.text('正则', 'Regex'),
          value: regexSummary ?? s.text('未启用', 'Off'),
          onTap: hasSession ? _afterClose(context, onOpenRegex) : null,
        ),
      _QuickGridTile(
        tileKey: const Key('current-session-search'),
        icon: NyxIcons.search,
        label: s.text('会话搜索', 'Search'),
        value: s.text('查找记录', 'Find messages'),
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
                        s.text('当前会话', 'Current session'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: nyx.text,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: s.close,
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
                              s.text(
                                '未选择会话 · 请先打开历史对话或选择角色',
                                'No active session · Open history or choose a character',
                              ),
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
                              s.text('仅此会话使用独立模型', 'Session-specific model'),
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
                            child: Text(s.text('沿用全局模型', 'Use global')),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (hasSession && onThinkingModeChanged != null) ...[
                    _DrawerCardGroup(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.psychology_outlined,
                                    size: 18,
                                    color: nyx.muted,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      s.text('模型思考', 'Model thinking'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w500,
                                            color: nyx.text,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              NyxSegmentedControl<ThinkingMode?>(
                                key: const Key('current-session-thinking-mode'),
                                compact: true,
                                segments: [
                                  NyxSegment<ThinkingMode?>(
                                    value: null,
                                    label: s.text('跟随模型', 'Model'),
                                  ),
                                  NyxSegment<ThinkingMode?>(
                                    value: ThinkingMode.enabled,
                                    label: s.text('开启', 'On'),
                                  ),
                                  NyxSegment<ThinkingMode?>(
                                    value: ThinkingMode.disabled,
                                    label: s.text('关闭', 'Off'),
                                  ),
                                ],
                                selected:
                                    thinkingModeOverride == ThinkingMode.auto
                                    ? null
                                    : thinkingModeOverride,
                                onChanged: canChangeModel
                                    ? onThinkingModeChanged
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  _DrawerCardGroup(
                    children: [
                      if (onOpenPersona case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-persona'),
                          icon: NyxIcons.personas,
                          title: s.text('人设', 'Persona'),
                          trailingValue: resolvedPersonaLabel,
                          trailingNote: followsDefaultPersona
                              ? null
                              : s.text('仅此会话', 'Session only'),
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                      if (onOpenGroup case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-group'),
                          icon: NyxIcons.group,
                          title: s.text('群聊成员', 'Group members'),
                          trailingValue: resolvedGroupSummary,
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                      if (hasSession && onOpenVisualStudio != null)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-visual-studio'),
                          icon: Icons.image_outlined,
                          title: s.text('角色形象', 'Character visuals'),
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
                            s.text('自动生成配图', 'Auto-generate images'),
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
                          title: s.text('正则', 'Regex'),
                          trailingValue: regexSummary,
                          onTap: _afterClose(context, onOpenRegex),
                        ),
                      if (hasSession && onOpenQuickPhrases != null)
                        _DrawerEntryTile(
                          icon: NyxIcons.quickPhrases,
                          title: s.text('快捷短语', 'Quick phrases'),
                          trailingValue: quickPhraseSummary,
                          onTap: _afterClose(context, onOpenQuickPhrases!),
                        ),
                      if (hasSession && onOpenBookmarks != null)
                        _DrawerEntryTile(
                          icon: NyxIcons.bookmarks,
                          title: s.text('会话书签', 'Bookmarks'),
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
                              s.text('更多资源', 'More resources'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: nyx.text,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            children: [
                              if (canUsePlugins)
                                _DrawerEntryTile(
                                  icon: NyxIcons.plugins,
                                  title: s.text('插件', 'Plugins'),
                                  onTap: _afterClose(context, onOpenPlugins),
                                ),
                              if (onOpenSessionNote case final note?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-session-note'),
                                  icon: NyxIcons.notes,
                                  title: s.text('作者注释', "Author's note"),
                                  trailingValue: sessionNoteEnabled
                                      ? s.text('已启用', 'On')
                                      : s.text('未启用', 'Off'),
                                  onTap: _afterClose(context, note),
                                ),
                              if (onOpenStoryScript case final script?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-story-script'),
                                  icon: NyxIcons.storyScript,
                                  title: s.text('剧情剧本', 'Story script'),
                                  trailingValue: resolvedStoryScriptSummary,
                                  onTap: _afterClose(context, script),
                                ),
                              if (onOpenRules case final open?)
                                _DrawerEntryTile(
                                  tileKey: const Key('current-session-rules'),
                                  icon: NyxIcons.rules,
                                  title: s.text(
                                    '对话规则与变量',
                                    'Rules & variables',
                                  ),
                                  onTap: _afterClose(context, open),
                                ),
                              if (onOpenSampling case final open?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.sampling,
                                  title: s.text('会话采样', 'Sampling'),
                                  onTap: canChangeModel
                                      ? _afterClose(context, open)
                                      : null,
                                ),
                              if (onOpenCharacterOverrides case final open?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.characterOverrides,
                                  title: s.text('角色提示词', 'Character prompts'),
                                  onTap: canChangeModel
                                      ? _afterClose(context, open)
                                      : null,
                                ),
                              if (onPreviewPrompt case final preview?)
                                _DrawerEntryTile(
                                  icon: NyxIcons.promptPreview,
                                  title: s.text('提示词预览', 'Prompt preview'),
                                  onTap: canPreviewPrompt
                                      ? _afterClose(context, preview)
                                      : null,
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
                          label: s.text('重新开始', 'Restart'),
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
                          label: s.text('统计', 'Stats'),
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
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: highlight
              ? nyx.accent.withValues(alpha: 0.55)
              : nyx.border.withValues(alpha: isDark ? 0.65 : 0.72),
          width: highlight ? 1 : 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: highlight
                            ? nyx.accent.withValues(alpha: 0.14)
                            : nyx.surfaceAlt,
                        borderRadius: BorderRadius.circular(10),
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
