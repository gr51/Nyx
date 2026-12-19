// 装配聊天页左右抽屉：会话历史列表、当前会话设置入口与导入导出动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_bookmarks_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_history_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_model_selection_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_transfer_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../domain/models/readable_transcript_format.dart';
import 'chat_history_controls.dart';
import 'chat_history_drawer.dart';
import 'chat_session_actions.dart';
import 'chat_transfer_actions.dart';
import 'current_session_drawer.dart';

/// 左侧会话抽屉；列表数据、筛选与搜索状态都来自页面持有的历史视图模型。
class ChatPageHistoryDrawer extends StatelessWidget {
  const ChatPageHistoryDrawer({
    super.key,
    required this.drawerKey,
    required this.model,
    required this.history,
    required this.ready,
    required this.onOpenCharacters,
    required this.onOpenStudio,
    required this.onImport,
    required this.onNewSession,
    required this.onOpenSession,
  });

  final Key drawerKey;
  final ChatViewModel? model;
  final ChatHistoryViewModel? history;
  final bool ready;
  final VoidCallback? onOpenCharacters;
  final VoidCallback onOpenStudio;
  final VoidCallback? onImport;
  final VoidCallback? onNewSession;
  final ValueChanged<String> onOpenSession;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final history = this.history;
    final model = this.model;
    return ChatHistoryDrawer(
      key: drawerKey,
      onOpenCharacters: onOpenCharacters,
      onOpenStudio: onOpenStudio,
      onImport: onImport,
      sessions:
          history?.visibleSessions(model?.sessions ?? const []) ??
          model?.sessions ??
          const [],
      controls: history == null
          ? null
          : ChatHistoryControls(
              query: history.query,
              archivedView: history.archivedView,
              enabled: ready,
              onQueryChanged: history.setQuery,
              onArchivedViewChanged: history.setArchivedView,
              loadFailed: history.loadFailed,
              saveFailed: history.saveFailed,
              onRetry: history.load,
            ),
      isPinned: history?.isPinned,
      emptyMessage: history?.query.trim().isNotEmpty == true
          ? s.text('没有匹配的对话', 'No matching conversations')
          : history?.archivedView == true
          ? s.text('没有已归档的对话', 'No archived conversations')
          : s.text('还没有对话', 'No conversations yet'),
      selectedSessionId: model?.sessionId,
      loading: model?.loading ?? false,
      loadFailed: model?.loadFailed ?? false,
      hasUnreadableRecords: model?.hasUnreadableRecords ?? false,
      onNewSession: model == null ? null : onNewSession,
      onOpenSession: onOpenSession,
      onRetryLoad: model?.loadSessions,
      onRetrySave: (id) => model?.retrySave(id),
      sessionActions: model == null
          ? null
          : (session) => ChatSessionActions(
              session: session,
              onRename: model.canManageSession(session.id)
                  ? (title) => model.renameSession(session.id, title)
                  : null,
              onDelete: model.canDeleteSession(session.id)
                  ? () => model.deleteSession(session.id)
                  : null,
              pinned: history?.isPinned(session.id) ?? false,
              archived: history?.isArchived(session.id) ?? false,
              onTogglePin:
                  history?.canOrganize == true &&
                      model.canManageSession(session.id)
                  ? () => model.canManageSession(session.id)
                        ? history!.togglePin(session.id)
                        : Future.value(false)
                  : null,
              onToggleArchive:
                  history?.canOrganize == true &&
                      model.canManageSession(session.id)
                  ? () => model.canManageSession(session.id)
                        ? history!.toggleArchive(session.id)
                        : Future.value(false)
                  : null,
            ),
    );
  }
}

/// 右侧当前会话抽屉；只投影页面计算的摘要并转发会话级导航，不做全局管理。
class ChatPageSessionDrawer extends StatelessWidget {
  const ChatPageSessionDrawer({
    super.key,
    required this.drawerKey,
    required this.model,
    required this.bookmarks,
    required this.modelChoices,
    required this.transfer,
    required this.presetNames,
    required this.pluginExports,
    required this.hasSession,
    required this.canChangeModel,
    required this.canUsePlugins,
    required this.hasTransferRepository,
    required this.hasTranscriptExporter,
    required this.onNavigateAfterClose,
    required this.onOpenBookmarks,
    required this.onOpenSampling,
    required this.onOpenCharacterOverrides,
    required this.onOpenSessionNote,
    required this.onOpenStoryScript,
    required this.onOpenSessionMemory,
    this.onOpenVisualStudio,
    this.autoGenerateImages = false,
    this.onToggleAutoGenerateImages,
    required this.onOpenAppearance,
    required this.onOpenModelSettings,
    required this.onUseGlobalModel,
    required this.onOpenPersona,
    required this.onOpenGroup,
    required this.onOpenPresets,
    required this.onOpenPlugins,
    required this.onOpenQuickPhrases,
    required this.onOpenLorebooks,
    required this.onOpenRegex,
    required this.onOpenSearch,
    required this.onRestart,
    required this.onOpenStats,
    required this.onPreviewPrompt,
    required this.onOpenTables,
    required this.onOpenRules,
    required this.onClose,
  });

  final Key drawerKey;
  final ChatViewModel? model;
  final ChatBookmarksViewModel? bookmarks;
  final ChatModelSelectionViewModel? modelChoices;
  final ChatTransferViewModel? transfer;
  final Map<String, String> presetNames;
  final List<({String label, VoidCallback onExport})> pluginExports;
  final bool hasSession;
  final bool canChangeModel;
  final bool canUsePlugins;
  final bool hasTransferRepository;
  final bool hasTranscriptExporter;
  final ValueChanged<VoidCallback> onNavigateAfterClose;
  final VoidCallback? onOpenBookmarks;
  final VoidCallback? onOpenSampling;
  final VoidCallback? onOpenCharacterOverrides;
  final VoidCallback? onOpenSessionNote;
  final VoidCallback? onOpenStoryScript;
  final VoidCallback? onOpenSessionMemory;
  final VoidCallback? onOpenVisualStudio;
  final bool autoGenerateImages;
  final ValueChanged<bool>? onToggleAutoGenerateImages;
  final VoidCallback onOpenAppearance;
  final VoidCallback onOpenModelSettings;
  final VoidCallback onUseGlobalModel;
  final VoidCallback? onOpenPersona;
  final VoidCallback? onOpenGroup;
  final VoidCallback onOpenPresets;
  final VoidCallback onOpenPlugins;
  final VoidCallback onOpenQuickPhrases;
  final VoidCallback onOpenLorebooks;
  final VoidCallback onOpenRegex;
  final VoidCallback onOpenSearch;
  final VoidCallback? onRestart;
  final VoidCallback? onOpenStats;
  final VoidCallback? onPreviewPrompt;
  final VoidCallback? onOpenTables;
  final VoidCallback? onOpenRules;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final model = this.model;
    final session = model?.currentSession;
    final bookmarks = this.bookmarks;
    final transfer = this.transfer;
    return CurrentSessionDrawer(
      key: drawerKey,
      onNavigateAfterClose: onNavigateAfterClose,
      onOpenBookmarks: onOpenBookmarks,
      onOpenSampling: onOpenSampling,
      onOpenCharacterOverrides: onOpenCharacterOverrides,
      onOpenSessionNote: onOpenSessionNote,
      onOpenStoryScript: onOpenStoryScript,
      storyScriptSummary:
          model?.storyScript.summaryLabel ?? s.text('未启用', 'Off'),
      onOpenSessionMemory: onOpenSessionMemory,
      onOpenVisualStudio: onOpenVisualStudio,
      autoGenerateImages: autoGenerateImages,
      onToggleAutoGenerateImages: onToggleAutoGenerateImages,
      sessionNoteEnabled:
          model?.sessionNote.enabled == true &&
          (model?.sessionNote.text.trim().isNotEmpty ?? false),
      onOpenAppearance: onOpenAppearance,
      onOpenModelSettings: onOpenModelSettings,
      onUseGlobalModel: onUseGlobalModel,
      onOpenPersona: onOpenPersona,
      onOpenGroup: onOpenGroup,
      groupSummary: session?.group == null
          ? s.text('添加群聊成员', 'Add group members')
          : s.text(
              '${session!.group!.members.length} 人 · '
                  '${switch (session.group!.turnMode) {
                    ChatGroupTurnMode.roundRobin => '轮转',
                    ChatGroupTurnMode.modelPicks => '模型选人',
                    ChatGroupTurnMode.manual => '手动',
                  }}',
              '${session.group!.members.length} members · '
                  '${switch (session.group!.turnMode) {
                    ChatGroupTurnMode.roundRobin => 'Round robin',
                    ChatGroupTurnMode.modelPicks => 'Model picks',
                    ChatGroupTurnMode.manual => 'Manual',
                  }}',
            ),
      personaLabel: model?.persona?.name ?? s.text('未设置人设', 'No persona'),
      followsDefaultPersona:
          session?.personaId == null ||
          model?.persona?.id != session?.personaId,
      modelLabel:
          modelChoices?.label(session?.modelTarget) ?? s.text('模型', 'Model'),
      followsGlobalModel: session?.modelTarget == null,
      thinkingModeOverride: model?.thinkingModeOverride,
      onThinkingModeChanged: model?.setThinkingModeOverride,
      hasSession: hasSession,
      canChangeModel: canChangeModel,
      onOpenPresets: onOpenPresets,
      canUsePlugins: canUsePlugins,
      onOpenPlugins: onOpenPlugins,
      onOpenQuickPhrases: onOpenQuickPhrases,
      onOpenLorebooks: onOpenLorebooks,
      onOpenRegex: onOpenRegex,
      onOpenSearch: onOpenSearch,
      onRestart: onRestart,
      onOpenStats: onOpenStats,
      onPreviewPrompt: onPreviewPrompt,
      canPreviewPrompt: model?.canPreviewPrompt ?? false,
      onOpenTables: onOpenTables,
      onOpenRules: onOpenRules,
      presetSummary: switch (session?.resources.presetMode) {
        ChatPresetMode.selected =>
          presetNames[session?.resources.presetId] ?? s.text('已指定', 'Selected'),
        ChatPresetMode.none => s.text('已关闭', 'Off'),
        ChatPresetMode.inherit => s.text('沿用全局', 'Global'),
        null => null,
      },
      worldbookSummary: () {
        final resources = session?.resources;
        if (resources == null) return null;
        final count =
            resources.worldbookIds.length +
            (resources.characterWorldbookId != null ? 1 : 0);
        return count > 0
            ? s.text('$count 本', '$count active')
            : s.text('未启用', 'Off');
      }(),
      regexSummary: () {
        final resources = session?.resources;
        if (resources == null) return null;
        return resources.regexRuleIds.isNotEmpty
            ? s.text(
                '${resources.regexRuleIds.length} 条',
                '${resources.regexRuleIds.length} active',
              )
            : resources.usesPresetRegex
            ? s.text('随预设', 'With preset')
            : s.text('未启用', 'Off');
      }(),
      quickPhraseSummary: () {
        final resources = session?.resources;
        if (resources == null) return null;
        return resources.quickPhraseIds.isNotEmpty
            ? s.text(
                '${resources.quickPhraseIds.length} 条',
                '${resources.quickPhraseIds.length} active',
              )
            : s.text('未启用', 'Off');
      }(),
      bookmarkSummary: bookmarks == null
          ? null
          : (bookmarks.bookmarks.isNotEmpty
                ? s.text(
                    '${bookmarks.bookmarks.length} 条',
                    '${bookmarks.bookmarks.length}',
                  )
                : s.text('暂无', 'None')),
      transferActions: transfer == null && (model == null || session == null)
          ? null
          : ChatTransferActions(
              asDrawerTile: true,
              pluginExports: transfer != null && transfer.available
                  ? pluginExports
                  : const [],
              onImport:
                  transfer != null &&
                      transfer.available &&
                      hasTransferRepository
                  ? transfer.importChat
                  : null,
              onExportText:
                  transfer != null &&
                      transfer.available &&
                      hasTranscriptExporter
                  ? () => transfer.exportReadable(
                      ReadableTranscriptFormat.txt,
                      () => confirmReadableExport(context),
                    )
                  : null,
              onExportMarkdown:
                  transfer != null &&
                      transfer.available &&
                      hasTranscriptExporter
                  ? () => transfer.exportReadable(
                      ReadableTranscriptFormat.markdown,
                      () => confirmReadableExport(context),
                    )
                  : null,
              onExportCardState: model != null && session != null
                  ? () {
                      final exported = model.exportCardStateJson();
                      if (exported != null) {
                        showCardStateExportDialog(context, exported);
                      }
                    }
                  : null,
              onImportCardState:
                  model != null && session != null && model.canEditMessages
                  ? () => showCardStateImportDialog(
                      context,
                      model.importCardStateJson,
                    )
                  : null,
              error: transfer?.error,
            ),
      onClose: onClose,
    );
  }
}
