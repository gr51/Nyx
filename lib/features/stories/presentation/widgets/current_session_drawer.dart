// 组装仅属于当前会话的模型、人设、外观与资源入口，不转发全局管理动作。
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
    this.onUseGlobalModel,
    this.onOpenPersona,
    this.onOpenSessionNote,
    this.onOpenSessionMemory,
    this.onOpenBookmarks,
    this.onOpenCharacterOverrides,
    this.onOpenSampling,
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
  final VoidCallback? onUseGlobalModel;

  /// Null where personas are not available; the entry is then hidden.
  final VoidCallback? onOpenPersona;
  final VoidCallback? onOpenSessionNote;
  final VoidCallback? onOpenSessionMemory;
  final VoidCallback? onOpenBookmarks;
  final VoidCallback? onOpenCharacterOverrides;
  final VoidCallback? onOpenSampling;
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

  void _close(BuildContext context) {
    if (onClose case final close?) {
      close();
    } else {
      Scaffold.maybeOf(context)?.closeEndDrawer();
    }
  }

  VoidCallback _afterClose(BuildContext context, VoidCallback action) => () {
    _close(context);
    action();
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Drawer(
      width: (MediaQuery.sizeOf(context).width * 0.84).clamp(0.0, 420.0),
      backgroundColor: context.nyx.surface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 12),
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
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  ListTile(
                    key: const Key('current-session-model'),
                    title: Text(modelLabel),
                    subtitle: Text(followsGlobalModel ? '沿用全局' : '仅此会话'),
                    leading: const Icon(Icons.memory_outlined),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: hasSession && canChangeModel
                        ? _afterClose(context, onOpenModelSettings)
                        : null,
                  ),
                  if (!followsGlobalModel && onUseGlobalModel != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: hasSession && canChangeModel
                              ? onUseGlobalModel
                              : null,
                          child: const Text('沿用全局模型'),
                        ),
                      ),
                    ),
                  if (onOpenPersona case final open?)
                    ListTile(
                      key: const Key('current-session-persona'),
                      title: Text(
                        personaLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(followsDefaultPersona ? '沿用默认' : '仅此会话'),
                      leading: const Icon(Icons.person_outline_rounded),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: hasSession && canChangeModel
                          ? _afterClose(context, open)
                          : null,
                    ),
                  if (hasSession)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                      child: AppearanceQuickControls(
                        onOpen: _afterClose(context, onOpenAppearance),
                        onSelectTheme: onSelectTheme,
                        onLayoutChanged: onLayoutChanged,
                        onReadingSizeChanged: onReadingSizeChanged,
                      ),
                    )
                  else
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('未选择会话'),
                    ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      20,
                      18,
                      20,
                      4,
                    ),
                    child: Text('会话资源', style: theme.textTheme.labelMedium),
                  ),
                  if (onOpenSampling case final open?)
                    ListTile(title: const Text('会话采样'), leading: const Icon(Icons.tune),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: hasSession && canChangeModel ? _afterClose(context, open) : null),
                  if (onOpenCharacterOverrides case final open?)
                    ListTile(title: const Text('角色提示词'), leading: const Icon(Icons.person_outline),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: hasSession && canChangeModel ? _afterClose(context, open) : null),
                  if (onOpenBookmarks case final open?)
                    ListTile(title: const Text('会话书签'), leading: const Icon(Icons.bookmark_outline),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: hasSession ? _afterClose(context, open) : null),
                  if (onOpenSessionNote case final note?)
                    ListTile(
                      key: const Key('current-session-note'),
                      title: const Text('会话备注'),
                      subtitle: Text(sessionNoteEnabled ? '仅此会话 · 已启用' : '仅此会话'),
                      leading: const Icon(Icons.sticky_note_2_outlined),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: hasSession ? _afterClose(context, note) : null,
                    ),
                  if (onOpenSessionMemory case final memory?)
                    ListTile(
                      key: const Key('current-session-memory'),
                      title: const Text('长期记忆'),
                      subtitle: const Text('管理本会话记忆条目与注入'),
                      leading: const Icon(Icons.psychology_outlined),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: hasSession ? _afterClose(context, memory) : null,
                    ),
                  if (onPreviewPrompt case final preview?)
                    ListTile(
                      title: const Text('提示词预览'),
                      leading: const Icon(Icons.article_outlined),
                      onTap: hasSession && canPreviewPrompt
                          ? _afterClose(context, preview)
                          : null,
                    ),
                  for (final (title, icon, open) in [
                    ('预设', Icons.tune_rounded, onOpenPresets),
                    ('世界书', Icons.menu_book_outlined, onOpenLorebooks),
                    ('正则', Icons.code_rounded, onOpenRegex),
                    if (canUsePlugins)
                      ('插件', Icons.extension_outlined, onOpenPlugins),
                    if (onOpenQuickPhrases case final open?)
                      ('快捷短语', Icons.add_comment_outlined, open),
                  ])
                    ListTile(
                      title: Text(title),
                      leading: Icon(icon),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: hasSession ? _afterClose(context, open) : null,
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.outlineVariant),
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: hasSession
                      ? _afterClose(context, onOpenSearch)
                      : null,
                  icon: const Icon(Icons.search_rounded),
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
