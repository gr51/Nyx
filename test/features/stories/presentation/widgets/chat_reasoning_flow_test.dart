// 用真实聊天状态验证三布局的临时推理、正文搜索履历隔离及结束和换会话后的清理。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_reasoning_panel.dart';
import 'package:nyx/features/stories/presentation/widgets/message_context_sheet.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_galgame_stage.dart';

import '../../../../support/chat_interaction_fixture.dart';

Finder get _reasoningText => find.descendant(
  of: find.byType(ChatReasoningPanel),
  matching: find.byType(SelectableText),
);

Future<void> _expand(WidgetTester tester) async {
  await tester.ensureVisible(find.text('思考过程'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('思考过程'));
  await tester.pumpAndSettle();
}

void main() {
  for (final mode in NyxLayoutMode.values) {
    testWidgets('${mode.name} 推理增量不混入正文、操作预览、搜索和履历，完成后移除', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode, turns: []);
      await fixture.mount(tester);
      expect(fixture.model.generatingReasoning, isNull);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(fixture.model.send('合成问题'), isTrue);
      await tester.pumpAndSettle();
      expect(fixture.transport.calls, hasLength(1));
      final call = fixture.transport.calls.single;
      call.text('当前流式正文');
      await tester.pumpAndSettle();
      expect(find.byType(ChatReasoningPanel), findsNothing);
      call.reasoning('独立推理线索');
      await tester.pumpAndSettle();
      expect(find.byType(ChatReasoningPanel), findsOneWidget);
      expect(_reasoningText, findsNothing);
      expect(find.text('当前流式正文'), findsOneWidget);
      expect(fixture.latestMessage.body, '当前流式正文');
      expect(fixture.latestMessage.textAt(0), '当前流式正文');
      await _expand(tester);
      expect(tester.widget<SelectableText>(_reasoningText).data, '独立推理线索');
      call.reasoning('，第二段');
      await tester.pumpAndSettle();
      expect(tester.widget<SelectableText>(_reasoningText).data, '独立推理线索，第二段');

      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(find.byTooltip('消息操作'));
        await tester.pumpAndSettle();
      } else {
        await tester.longPress(find.text('当前流式正文'));
        await tester.pumpAndSettle();
      }
      final menu = find.byType(MessageContextSheet);
      expect(tester.widget<MessageContextSheet>(menu).preview, '当前流式正文');
      expect(find.descendant(of: menu, matching: find.byType(ChatReasoningPanel)), findsNothing);
      Navigator.of(tester.element(menu)).pop();
      await tester.pumpAndSettle();

      await fixture.search(tester, '独立推理线索');
      expect(find.text('无匹配'), findsOneWidget);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      await fixture.search(tester, '当前流式正文');
      expect(find.text('1/1'), findsOneWidget);
      expect(fixture.latestMessage.body, '当前流式正文');
      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pumpAndSettle();

      fixture.layout.value = NyxLayoutMode.galgame;
      await tester.pumpAndSettle();
      final stage = tester.widget<NyxGalgameStage>(find.byType(NyxGalgameStage));
      expect(stage.text, '当前流式正文');
      expect(stage.reasoning, '独立推理线索，第二段');
      expect(find.byType(ChatReasoningPanel), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '对话履历'));
      await tester.pumpAndSettle();
      final backlog = find.byType(BottomSheet);
      expect(find.descendant(of: backlog, matching: find.text('当前流式正文')), findsOneWidget);
      expect(find.descendant(of: backlog, matching: find.byType(ChatReasoningPanel)), findsNothing);
      expect(find.descendant(of: backlog, matching: find.textContaining('独立推理线索')), findsNothing);
      await tester.tap(find.byTooltip('关闭履历'));
      await tester.pumpAndSettle();

      fixture.layout.value = mode;
      await tester.pumpAndSettle();
      call.finish();
      await tester.pumpAndSettle();
      expect(fixture.model.generatingReasoning, isNull);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(find.text('当前流式正文'), findsOneWidget);
      fixture.model.openSession(ChatInteractionFixture.secondSession);
      await tester.pumpAndSettle();
      fixture.model.openSession(ChatInteractionFixture.firstSession);
      await tester.pumpAndSettle();
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(fixture.model.turns.single.assistantText, '当前流式正文');
      expect(tester.takeException(), isNull);
    });

    testWidgets('${mode.name} 换会话立即清除推理，旧流事件不污染新一轮', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode, turns: []);
      await fixture.mount(tester);
      expect(fixture.model.send('第一会话问题'), isTrue);
      await tester.pumpAndSettle();
      final old = fixture.transport.calls.single;
      old.text('旧正文');
      old.reasoning('旧推理');
      await tester.pumpAndSettle();
      expect(find.byType(ChatReasoningPanel), findsOneWidget);
      fixture.model.openSession(ChatInteractionFixture.secondSession);
      await tester.pumpAndSettle();
      expect(fixture.model.generatingReasoning, isNull);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      old.reasoning('过期增量');
      await tester.pumpAndSettle();
      expect(find.text('过期增量'), findsNothing);
      expect(find.byType(ChatReasoningPanel), findsNothing);
      expect(fixture.model.turns.single.assistantText, '另一会话版本甲');
      expect(tester.takeException(), isNull);
    });
  }
}
