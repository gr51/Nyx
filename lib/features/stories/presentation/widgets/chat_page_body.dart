// 组装聊天主内容区：生图上下文、附件上下文、内联卡片绑定、消息流、批量操作条与插件面板。
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'package:nyx/features/image_generation/domain/services/image_generation_scheduler.dart';
import 'package:nyx/features/image_generation/presentation/widgets/image_generation_scope.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_message_visibility.dart';
import '../../domain/repositories/chat_image_repository.dart';
import '../view_models/chat_bookmarks_view_model.dart';
import '../view_models/chat_input_state.dart';
import '../view_models/chat_view_model.dart';
import 'chat_batch_action_bar.dart';
import 'chat_compatibility_surface.dart';
import 'chat_conversation.dart';
import 'chat_empty_state.dart';
import 'chat_page_composer_panels.dart';

class ChatPageBody extends StatelessWidget {
  const ChatPageBody({
    super.key,
    required this.model,
    required this.character,
    required this.ready,
    required this.binding,
    required this.imageScheduler,
    required this.imageRepository,
    required this.header,
    required this.messages,
    required this.status,
    required this.greetingControls,
    required this.searchOpen,
    required this.bookmarks,
    required this.onSearchQueryChanged,
    required this.onCloseSearch,
    required this.onOpenCharacters,
    required this.onOpenImport,
    required this.onOpenHistory,
    required this.onOpenVisualStudio,
    required this.onOpenImageGenerationSettings,
    required this.draftController,
    required this.draftFocusNode,
    required this.inputState,
    required this.displayState,
    required this.onOpenActions,
    required this.stageBackground,
    required this.stageSprite,
    required this.onSend,
    required this.batchSelecting,
    required this.batchSelectedCount,
    required this.batchBusy,
    required this.onApplyBatchVisibility,
    required this.onClearBatchSelection,
    required this.pluginPanel,
    this.floatingPanel,
  });

  final ChatViewModel? model;
  final CharacterCard? character;
  final bool ready;
  final ChatInlineCardBinding binding;
  final ImageGenerationScheduler imageScheduler;
  final ChatImageRepository imageRepository;
  final Widget header;
  final List<Widget> messages;
  final Widget? status;
  final Widget? greetingControls;
  final bool searchOpen;
  final ChatBookmarksViewModel? bookmarks;
  final ValueChanged<String>? onSearchQueryChanged;
  final VoidCallback onCloseSearch;
  final VoidCallback onOpenCharacters;
  final VoidCallback onOpenImport;
  final VoidCallback onOpenHistory;
  final void Function({String? messageKey, String? sceneText})
  onOpenVisualStudio;
  final VoidCallback onOpenImageGenerationSettings;
  final TextEditingController? draftController;
  final FocusNode? draftFocusNode;
  final ValueListenable<ChatInputState>? inputState;
  final ValueListenable<ChatDisplayState>? displayState;
  final VoidCallback onOpenActions;
  final ImageProvider<Object>? stageBackground;
  final ImageProvider<Object>? stageSprite;
  final ValueChanged<String>? onSend;
  final bool batchSelecting;
  final int batchSelectedCount;
  final bool batchBusy;
  final ValueChanged<ChatMessageVisibility> onApplyBatchVisibility;
  final VoidCallback onClearBatchSelection;
  final Widget pluginPanel;
  final Widget? floatingPanel;

  @override
  Widget build(BuildContext context) {
    final currentModel = model;
    return ImageGenerationScope(
      scheduler: imageScheduler,
      sessionId: currentModel?.sessionId,
      onOpenStudio: ({messageKey, sceneText}) =>
          onOpenVisualStudio(messageKey: messageKey, sceneText: sceneText),
      onOpenSettings: onOpenImageGenerationSettings,
      child: ChatPageComposerAttachmentScope(
        model: currentModel,
        repository: imageRepository,
        child: ChatConversation(
          key: ValueKey(
            currentModel?.sessionId ?? character?.id ?? 'unselected',
          ),
          header: header,
          searchOpen: searchOpen,
          bookmarkTarget: bookmarks?.target,
          bookmarkRequest: bookmarks?.navigationRequest ?? 0,
          onCloseBookmark: bookmarks?.closeNavigation,
          onSearchQueryChanged: onSearchQueryChanged,
          onCloseSearch: onCloseSearch,
          transcriptLoading: binding.loading,
          wrapTranscript: (transcript, {required active}) {
            // 展开编辑器时对话子树已 Offstage，继续保留楼层挂载。
            return ChatInlineCompatibilityScope(
              messageKey: binding.messageKey,
              card: binding.card,
              segment: binding.segment == null
                  ? null
                  : (
                      start: binding.segment!.start,
                      end: binding.segment!.end,
                      frameIndex: binding.segment!.frameIndex,
                    ),
              segments: [
                for (final slot in binding.segments)
                  (
                    start: slot.segment.start,
                    end: slot.segment.end,
                    frameIndex: slot.segment.frameIndex,
                    card: slot.card,
                  ),
              ],
              isHistoricalMessage: binding.isHistoricalMessage,
              canLoadMessage: binding.canLoadMessage,
              onLoadMessage: binding.onLoadMessage,
              onReturnToLatest: binding.onReturnToLatest,
              child: transcript,
            );
          },
          messages: messages,
          emptyState: !ready && status != null
              ? status!
              : ChatEmptyState(
                  onOpenCharacters: onOpenCharacters,
                  onOpenImport: onOpenImport,
                  hasCharacter: character != null,
                  onOpenHistory:
                      currentModel != null &&
                          currentModel.sessionId == null &&
                          currentModel.sessions.isNotEmpty
                      ? onOpenHistory
                      : null,
                  greetingControls: greetingControls,
                ),
          draftController: draftController,
          draftFocusNode: draftFocusNode,
          inputEnabled: ready,
          inputState: inputState,
          displayState: displayState,
          onOpenActions: onOpenActions,
          stageBackground: stageBackground,
          stageSprite: stageSprite,
          onSend: onSend,
          onSubmit: currentModel?.send,
          onStop: currentModel?.stop,
          status: ready ? status : null,
          bottomOverlay: batchSelecting
              ? ChatBatchActionBar(
                  selectedCount: batchSelectedCount,
                  busy: batchBusy,
                  onHide: () =>
                      onApplyBatchVisibility(ChatMessageVisibility.hidden),
                  onFold: () =>
                      onApplyBatchVisibility(ChatMessageVisibility.folded),
                  onRestore: () =>
                      onApplyBatchVisibility(ChatMessageVisibility.visible),
                  onDelete: () =>
                      onApplyBatchVisibility(ChatMessageVisibility.deleted),
                  onCancel: onClearBatchSelection,
                )
              : null,
          pluginPanel: pluginPanel,
          floatingPanel: floatingPanel,
        ),
      ),
    );
  }
}
