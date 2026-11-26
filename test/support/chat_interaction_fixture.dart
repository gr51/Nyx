// 用合成会话和内存仓库连接真实聊天状态、消息投影与三种排版，供交互测试复用。
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/services/chat_message_actions.dart';
import 'package:nyx/features/stories/presentation/services/chat_message_presenter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/in_chat_search_bar.dart';

import 'chat_session_storage_fixture.dart';
import 'memory_chat_generation_repository.dart';
import 'memory_chat_session_repository.dart';
import 'memory_model_connection_repository.dart';

ChatTurn interactionReplies(String id, String prefix, {int selected = 0}) =>
    ChatTurn.withReplies(
      id: id,
      userText: '$prefix问题',
      selectedReply: selected,
      replies: [
        for (final suffix in ['甲', '乙', '丙'])
          ChatReply(text: '$prefix版本$suffix', status: ChatTurnStatus.complete),
      ],
    );

final class ChatInteractionFixture {
  ChatInteractionFixture({
    NyxLayoutMode mode = NyxLayoutMode.bubble,
    List<ChatTurn>? turns,
  }) : layout = ValueNotifier(mode) {
    final character = storageCharacter();
    for (final id in [firstSession, secondSession]) {
      storage.records[id] = storageSnapshot(
        id: id,
        character: character,
        opening: '',
        draft: '',
        turns: id == firstSession
            ? turns ?? [
                interactionReplies('old', '历史', selected: 1),
                interactionReplies('latest', '最新'),
              ]
            : [interactionReplies('latest', '另一会话')],
      );
    }
    model = ChatViewModel(
      connections: MemoryModelConnectionRepository()
        ..connection = const ModelConnection(
          baseUrl: 'https://example.invalid/v1',
          apiKey: '',
          modelId: 'synthetic-model',
        ),
      generation: transport,
      sessions: storage,
      initialCharacter: character,
    );
  }

  static const firstSession = 'interaction-session-a';
  static const secondSession = 'interaction-session-b';
  final storage = MemoryChatSessionRepository();
  final transport = MemoryChatGenerationRepository();
  final ValueNotifier<NyxLayoutMode> layout;
  final searchOpen = ValueNotifier(false);
  final draft = TextEditingController();
  late final ChatViewModel model;
  List<Widget> _presented = const [];

  ChatDialogueMessage get latestMessage =>
      _presented.whereType<ChatDialogueMessage>().last;

  ChatDialogueMessage messageFor(String id) => _presented
      .whereType<ChatDialogueMessage>()
      .singleWhere((message) => message.key == ValueKey('assistant:$id'));

  Future<void> mount(
    WidgetTester tester, {
    bool narrow = false,
    bool reducedMotion = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = narrow
        ? const Size(320, 640)
        : const Size(400, 900);
    // addTearDown 在绑定停止刷新 fake-async 微任务后运行，此处直接 await 会永久挂起。
    // dispose 已发起尽力持久化，因此清理保持同步，等待断言由测试主体完成。
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      model.dispose();
      unawaited(transport.dispose());
      layout.dispose();
      searchOpen.dispose();
      draft.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });
    await model.ready;
    model.openSession(firstSession);
    await model.flush();
    await tester.pumpWidget(
      ValueListenableBuilder<NyxLayoutMode>(
        valueListenable: layout,
        builder: (context, mode, child) => MaterialApp(
          theme: buildNyxTheme(NyxTheme.paperInk.copyWith(layoutMode: mode)),
          themeAnimationDuration: Duration.zero,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(narrow ? 2 : 1),
              disableAnimations: reducedMotion,
            ),
            child: child!,
          ),
          home: child,
        ),
        child: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([model, searchOpen]),
            builder: (context, _) {
              _presented = presentChatMessages(
                character: model.character,
                opening: model.opening,
                turns: model.turns,
                sessionId: model.sessionId,
                openingVisibility: model.currentSession!.openingVisibility,
                generatingReasoning: model.generatingReasoning,
                actions: ChatMessageActions(context, model),
              );
              return ChatConversation(
                key: ValueKey(model.sessionId),
                header: const SizedBox(height: 48, child: Text('合成交互会话')),
                messages: _presented,
                emptyState: const Text('空对话'),
                onOpenActions: () {},
                draftController: draft,
                onSubmit: model.canSend ? model.send : null,
                onStop: model.busy ? model.stop : null,
                searchOpen: searchOpen.value,
                onCloseSearch: () => searchOpen.value = false,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    searchOpen.value = true;
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(InChatSearchBar),
        matching: find.byType(TextField),
      ),
      query,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
  }
}
