// 组装仅属于当前会话的主题、模型、人设与分层资源卡片，把高阶采样默认收起，不转发全局管理动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_quick_controls.dart';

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
    this.onSelectTheme,
    this.onLayoutChanged,
    this.onReadingSizeChanged,
    this.onClose,
    this.onNavigateAfterClose,
    this.onUseGlobalModel,
    this.onOpenPersona,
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

  final ValueChanged<NyxTheme>? onSelectTheme;
  final ValueChanged<NyxLayoutMode>? onLayoutChanged;
  final ValueChanged<double>? onReadingSizeChanged;
  final VoidCallback onOpenAppearance;
  final VoidCallback onOpenModelSettings;
  final VoidCallback onOpenPresets;
  final VoidCallback onOpenPlugins;
  final VoidCallback? onOpenQuickPhrases;
  final VoidCallback onOpenLorebooks;
  final VoidCallback onOpenRegex;
  final VoidCallback onOpenSearch;
  final VoidCallback? onClose;
  final ValueChanged<VoidCallback>? onNavigateAfterClose;
  final VoidCallback? onUseGlobalModel;

  /// Null where personas are not available; the entry is then hidden.
  final VoidCallback? onOpenPersona;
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
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return Drawer(
      width: (MediaQuery.sizeOf(context).width * 0.84).clamp(0.0, 420.0),
      backgroundColor: nyx.bg,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text('当前会话', style: theme.textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => _close(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: nyx.border.withValues(alpha: 0.7)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                children: [
                  if (hasSession) ...[
                    AppearanceQuickControls(
                      onOpen: _afterClose(context, onOpenAppearance),
                      onSelectTheme: onSelectTheme,
                      onLayoutChanged: onLayoutChanged,
                      onReadingSizeChanged: onReadingSizeChanged,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!hasSession) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: nyx.border.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 18,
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
                    const SizedBox(height: 16),
                  ],
                  _DrawerSectionLabel('当前配置'),
                  const SizedBox(height: 6),
                  _DrawerCardGroup(
                    children: [
                      _DrawerEntryTile(
                        tileKey: const Key('current-session-model'),
                        icon: Icons.memory_outlined,
                        title: modelLabel,
                        subtitle: followsGlobalModel ? '沿用全局' : '仅此会话',
                        onTap: hasSession && canChangeModel
                            ? _afterClose(context, onOpenModelSettings)
                            : null,
                      ),
                      if (!followsGlobalModel && onUseGlobalModel != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            50,
                            0,
                            14,
                            10,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ActionChip(
                              avatar: Icon(
                                Icons.restart_alt_rounded,
                                size: 15,
                                color: nyx.accent,
                              ),
                              label: const Text('沿用全局模型'),
                              labelStyle: theme.textTheme.labelMedium?.copyWith(
                                color: nyx.text,
                                fontWeight: FontWeight.w500,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              visualDensity: VisualDensity.compact,
                              side: BorderSide(color: nyx.border, width: 0.8),
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerLow,
                              onPressed: hasSession && canChangeModel
                                  ? onUseGlobalModel
                                  : null,
                            ),
                          ),
                        ),
                      if (onOpenPersona != null)
                        const Divider(height: 1, indent: 50),
                      if (onOpenPersona case final open?)
                        _DrawerEntryTile(
                          tileKey: const Key('current-session-persona'),
                          icon: Icons.face_outlined,
                          title: personaLabel,
                          subtitle: followsDefaultPersona ? '沿用默认' : '仅此会话',
                          onTap: hasSession && canChangeModel
                              ? _afterClose(context, open)
                              : null,
                        ),
                    ],
                  ),
                  if (hasSession) ...[
                    const SizedBox(height: 16),
                    _DrawerSectionLabel('常用资源'),
                    const SizedBox(height: 6),
                    _DrawerCardGroup(
                      children: [
                        _DrawerEntryTile(
                          icon: Icons.auto_fix_high_outlined,
                          title: '预设',
                          trailingValue: presetSummary,
                          onTap: _afterClose(context, onOpenPresets),
                        ),
                        _DrawerEntryTile(
                          icon: Icons.menu_book_outlined,
                          title: '世界书',
                          trailingValue: worldbookSummary,
                          onTap: _afterClose(context, onOpenLorebooks),
                        ),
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
                            subtitle: '对话表格提取、审阅与注入',
                            onTap: _afterClose(context, open),
                          ),
                      ],
                    ),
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
                              12,
                              2,
                              12,
                              2,
                            ),
                            leading: Icon(
                              Icons.tune_rounded,
                              size: 20,
                              color: nyx.muted,
                            ),
                            title: Text(
                              '更多资源',
                              style: theme.textTheme.titleSmall,
                            ),
                            subtitle: Text(
                              '记忆、注释、规则、聊天文件与高级参数',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            children: [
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
                              ?transferActions,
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
                              _DrawerEntryTile(
                                icon: Icons.code_rounded,
                                title: '正则',
                                trailingValue: regexSummary,
                                onTap: _afterClose(context, onOpenRegex),
                              ),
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
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: nyx.border.withValues(alpha: 0.7)),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: hasSession
                      ? _afterClose(context, onOpenSearch)
                      : null,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('会话内搜索'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerSectionLabel extends StatelessWidget {
  const _DrawerSectionLabel(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelMedium
          ?.copyWith(color: context.nyx.muted, fontWeight: FontWeight.w600),
    ),
  );
}

class _DrawerCardGroup extends StatelessWidget {
  const _DrawerCardGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: nyx.border, width: 0.9),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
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
    this.onTap,
  });

  final Key? tileKey;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingValue;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      key: tileKey,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 12, 4),
      visualDensity: VisualDensity.compact,
      leading: Icon(icon, size: 20, color: context.nyx.muted),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.nyx.muted,
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (trailingValue != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Text(
                trailingValue!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.nyx.muted,
                ),
              ),
            ),
          Icon(Icons.chevron_right_rounded, size: 18, color: context.nyx.muted),
        ],
      ),
      onTap: onTap,
    );
  }
}
