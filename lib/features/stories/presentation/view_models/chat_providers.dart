// 按聊天路由持有 ViewModel，并将会话通知桥接为独立的只读状态切片。
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_display_projection.dart';
import 'chat_input_state.dart';
import 'chat_message_stream_state.dart';
import 'chat_variable_state.dart';
import 'chat_view_model.dart';

export 'chat_input_state.dart' show ChatGenerationState, ChatRuntimePermissions;
export 'chat_message_stream_state.dart' show ChatMessageStreamState;
export 'chat_variable_state.dart' show ChatVariableState;

/// 工厂只在当前聊天路由创建时调用，资源实例仍由应用装配层注入。
final chatViewModelProvider = Provider.autoDispose
    .family<ChatViewModel, ChatViewModel Function()>((ref, create) {
      final model = create();
      ref.onDispose(model.dispose);
      return model;
    });

/// 除输入栏外，所有会话切片共享一条通知桥；桥接销毁时不回收 ViewModel。
final _chatChangesProvider = NotifierProvider.autoDispose
    .family<_ChatChanges, int, ChatViewModel Function()>(_ChatChanges.new);

final class _ChatChanges extends Notifier<int> {
  _ChatChanges(this._create);

  final ChatViewModel Function() _create;

  @override
  int build() {
    final subscriptionRef = ref;
    final model = subscriptionRef.watch(chatViewModelProvider(_create));
    void publish() {
      if (subscriptionRef.mounted) state++;
    }

    model.addListener(publish);
    subscriptionRef.onDispose(() => model.removeListener(publish));
    return 0;
  }
}

ChatViewModel _watchChatChanges(Ref ref, ChatViewModel Function() create) {
  ref.watch(_chatChangesProvider(create));
  return ref.watch(chatViewModelProvider(create));
}

final chatMessageStreamProvider = Provider.autoDispose
    .family<ChatMessageStreamState, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      final pending = model.pendingSendPreview;
      final session = model.currentSession;
      return ChatMessageStreamState.fromSession(
        session,
        pendingTurn: pending == null
            ? null
            : ChatPendingTurnPreview(
                text: pending.text,
                images: pending.images,
              ),
        streamOverride: model.deferredPresentationStream(session?.id),
      );
    });

/// 显示正则依赖规范消息、规则宏和推理；草稿正文不进入这条订阅链。
final chatDisplayProjectionProvider = Provider.autoDispose
    .family<ChatDisplayProjectionState, ChatViewModel Function()>((
      ref,
      create,
    ) {
      // The message provider and this projection share one bridge. Watching
      // both would run the projection twice for each model notification.
      ref.watch(_chatChangesProvider(create));
      final model = ref.read(chatViewModelProvider(create));
      final session = model.currentSession;
      final messages = ChatMessageStreamState.fromSession(
        session,
        streamOverride: model.deferredPresentationStream(session?.id),
      );
      final ruleIds = session?.resources.regexRuleIds ?? const <String>[];
      return ChatDisplayProjectionState(
        messages: messages,
        ruleIds: ruleIds,
        macros: ruleIds.isEmpty && session?.resources.usesPresetRegex != true
            ? null
            : session?.macros,
        reasoning: model.generatingReasoning,
        selection: session?.resources,
      );
    });

/// 聊天页顶栏只读取显式会话名称或角色名，不采用首条用户消息。
final chatSessionTitleProvider = Provider.autoDispose
    .family<String?, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      final session = model.currentSession;
      return session?.group == null
          ? session?.displayCharacterName
          : session?.customTitle ?? session?.displayCharacterName;
    });

final chatGenerationStateProvider = Provider.autoDispose
    .family<ChatGenerationState, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      return (
        sessionId: model.sessionId,
        busy: model.busy,
        impersonating: model.impersonating,
        generatingReasoning: model.generatingReasoning,
        failure: model.failure,
        acceptedTurnSerial: model.acceptedTurnSerial,
        acceptedTurnId: model.acceptedTurnId,
        completedReplySerial: model.completedReplySerial,
        completedReplyTurnId: model.completedReplyTurnId,
      );
    });

final chatVariableStateProvider = Provider.autoDispose
    .family<ChatVariableState, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      final sessionId = model.sessionId;
      return ChatVariableState(
        sessionId: sessionId,
        snapshot: sessionId == null
            ? null
            : model.readActiveVariableSnapshot(sessionId),
      );
    });

final chatRuntimePermissionsProvider = Provider.autoDispose
    .family<ChatRuntimePermissions, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      final token = model.captureSettings();
      return ChatRuntimePermissions(
        sessionId: model.sessionId,
        settingsEpoch: token?.epoch,
        activePluginGrants: [
          if (token != null)
            for (final grant in model.currentSession!.pluginGrants)
              if (model.isPluginGrantActive(token, grant)) grant,
        ],
        canChangeModel: model.canChangeModel,
        canEditMessages: model.canEditMessages,
        canChangeAppearance: model.canChangeAppearance,
        canChangeOpening: model.canChangeOpening,
      );
    });

/// 消息与工具栏所需的状态不读取草稿正文。
final chatDisplayStateProvider = Provider.autoDispose
    .family<ChatDisplayState, ChatViewModel Function()>((ref, create) {
      final model = _watchChatChanges(ref, create);
      return ChatDisplayState(
        sessionId: model.sessionId,
        loading: model.loading,
        loadFailed: model.loadFailed,
        busy: model.busy,
        impersonating: model.impersonating,
        canContinueLast: model.canContinueLast,
        canImpersonate: model.canImpersonate,
        canPreviewPrompt: model.canPreviewPrompt,
      );
    });

/// 草稿正文有独立通知，输入栏同时订阅草稿与会话状态。
final chatInputStateProvider = NotifierProvider.autoDispose
    .family<ChatInputStateNotifier, ChatInputState, ChatViewModel Function()>(
      ChatInputStateNotifier.new,
    );

final class ChatInputStateNotifier extends Notifier<ChatInputState> {
  ChatInputStateNotifier(this._create);

  final ChatViewModel Function() _create;

  @override
  ChatInputState build() {
    final subscriptionRef = ref;
    final model = subscriptionRef.watch(chatViewModelProvider(_create));
    final draftChanges = model.draftChanges;

    void publish() {
      if (!subscriptionRef.mounted) return;
      final next = _readInputState(model);
      if (state != next) state = next;
    }

    model.addListener(publish);
    draftChanges.addListener(publish);
    subscriptionRef.onDispose(() {
      model.removeListener(publish);
      draftChanges.removeListener(publish);
    });
    return _readInputState(model);
  }
}

ChatInputState _readInputState(ChatViewModel model) => ChatInputState(
  sessionId: model.sessionId,
  draft: model.draft,
  loading: model.loading,
  loadFailed: model.loadFailed,
  isCurrentSessionDeleting: model.isCurrentSessionDeleting,
  busy: model.busy,
  impersonating: model.impersonating,
  canSend: model.canSend,
  canContinueLast: model.canContinueLast,
  canImpersonate: model.canImpersonate,
  canPreviewPrompt: model.canPreviewPrompt,
);
