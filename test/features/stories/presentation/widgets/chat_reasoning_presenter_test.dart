// 验证消息投影只给最新可见生成中助手分配推理，并由消息组件拦截不适用状态。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/services/chat_message_presenter.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_reasoning_panel.dart';

ChatTurn _turn(
  String id, {
  ChatTurnStatus status = ChatTurnStatus.generating,
  ChatMessageVisibility visibility = ChatMessageVisibility.visible,
}) => ChatTurn.withReplies(
  id: id,
  userText: visibility == ChatMessageVisibility.deleted ? '' : '$id 用户正文',
  replies: [
    ChatReply(
      text: visibility == ChatMessageVisibility.deleted ? '' : '$id 助手正文',
      status: status,
    ),
  ],
  assistantVisibility: visibility,
);

Future<void> _mount(WidgetTester tester, List<Widget> messages) async {
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: Scaffold(
        body: SingleChildScrollView(child: Column(children: messages)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('只有最新可见生成中助手展示推理，用户及旧助手均不接收', (tester) async {
    final messages = presentChatMessages(
      character: null,
      opening: '',
      turns: [_turn('old'), _turn('latest')],
      generatingReasoning: '最新临时推理',
    );
    await _mount(tester, messages);
    final dialogues = messages.cast<ChatDialogueMessage>();
    expect(dialogues.where((message) => message.reasoning != null), hasLength(1));
    expect(dialogues.last.key, const ValueKey('assistant:latest'));
    expect(dialogues.last.reasoning, '最新临时推理');
    expect(dialogues.where((message) => message.isUser).every((message) => message.reasoning == null), isTrue);
    expect(find.byType(ChatReasoningPanel), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, '最新临时推理');
    expect(dialogues.last.body, 'latest 助手正文');
    expect(dialogues.last.textAt(0), 'latest 助手正文');
    expect(tester.takeException(), isNull);
  });

  for (final visibility in [
    ChatMessageVisibility.hidden,
    ChatMessageVisibility.folded,
    ChatMessageVisibility.deleted,
  ]) {
    testWidgets('最新助手为 ${visibility.name} 时不展示或向旧回合泄漏推理', (tester) async {
      final messages = presentChatMessages(
        character: null,
        opening: '',
        turns: [_turn('old'), _turn('latest', visibility: visibility)],
        generatingReasoning: '不应显示的推理',
      );
      await _mount(tester, messages);
      expect(messages.cast<ChatDialogueMessage>().every((message) => message.reasoning == null), isTrue);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(find.text('不应显示的推理'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final status in ChatTurnStatus.values.where((value) => value != ChatTurnStatus.generating)) {
    testWidgets('${status.name} 回合不会因为传入临时推理而显示面板', (tester) async {
      final messages = presentChatMessages(
        character: null,
        opening: '',
        turns: [_turn('old'), _turn('latest', status: status)],
        generatingReasoning: '已经失效的推理',
      );
      await _mount(tester, messages);
      expect(messages.cast<ChatDialogueMessage>().every((message) => message.reasoning == null), isTrue);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(find.text('latest 助手正文'), findsOneWidget);
    });
  }

  for (final state in ['user', 'hidden', 'folded', 'complete']) {
    testWidgets('直接构建 $state 消息也不会显示意外传入的推理', (tester) async {
      await _mount(tester, [
        ChatDialogueMessage(
          body: '合成正文',
          isUser: state == 'user',
          isHidden: state == 'hidden',
          isFolded: state == 'folded',
          isStreaming: state != 'complete',
          reasoning: '错误状态的推理',
        ),
      ]);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(find.text('错误状态的推理'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
