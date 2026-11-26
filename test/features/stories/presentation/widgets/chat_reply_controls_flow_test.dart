// 用真实聊天 ViewModel 验证受控回复分页、布局与履历正文、操作菜单及目标过期保护。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/presentation/widgets/message_context_sheet.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_galgame_stage.dart';

import '../../../../support/chat_interaction_fixture.dart';

Finder _iconButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

Finder _latestIconButton(NyxLayoutMode mode, String tooltip) => find.descendant(
  of: mode == NyxLayoutMode.galgame
      ? find.byType(NyxGalgameStage)
      : find.byKey(const ValueKey('assistant:latest')),
  matching: _iconButton(tooltip),
);

void _expectCurrentBody(ChatInteractionFixture fixture, String body) {
  final message = fixture.latestMessage;
  expect(message.replyControls, isNotNull);
  expect(message.body, body);
  // 受控消息只投影当前正文，索引不暴露未选中的持久化候选。
  for (var index = 0; index < message.replyCount; index++) {
    expect(message.textAt(index), body, reason: 'textAt($index) 应读取当前选中正文');
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

void main() {
  for (final mode in NyxLayoutMode.values) {
    testWidgets('${mode.name} 当前版本受控切换，布局和履历都读最新选中正文', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode);
      await fixture.mount(tester);
      final original = fixture.model.turns.last;
      expect(original.replies, hasLength(3));
      expect(fixture.latestMessage.replyControls?.index, 0);
      expect(fixture.latestMessage.replyControls?.total, 3);
      expect(fixture.latestMessage.replyControls?.previous, isNull);
      _expectCurrentBody(fixture, '最新版本甲');

      final pager = _latestIconButton(mode, '下一个备选回复');
      expect(pager, findsOneWidget);
      await tester.tap(pager);
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 1);
      expect(fixture.latestMessage.replyControls?.index, 1);
      _expectCurrentBody(fixture, '最新版本乙');
      expect(find.text('最新版本乙'), findsOneWidget);

      fixture.layout.value = mode == NyxLayoutMode.galgame
          ? NyxLayoutMode.bubble
          : NyxLayoutMode.galgame;
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 1);
      _expectCurrentBody(fixture, '最新版本乙');
      expect(find.text('最新版本乙'), findsOneWidget);

      fixture.layout.value = NyxLayoutMode.galgame;
      await _settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '对话履历'));
      await _settle(tester);
      final backlog = find.byType(BottomSheet);
      expect(find.descendant(of: backlog, matching: find.text('最新版本乙')), findsOneWidget);
      expect(find.descendant(of: backlog, matching: find.text('最新版本甲')), findsNothing);
      expect(find.descendant(of: backlog, matching: find.text('最新版本丙')), findsNothing);
      await tester.tap(find.descendant(of: backlog, matching: _iconButton('关闭履历')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${mode.name} 仅最新轮可切且分页边界和生成中操作禁用', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode);
      await fixture.mount(tester);
      final older = fixture.model.currentSession!.turns.first;
      // The VM selection API itself rejects an earlier turn even when it owns
      // multiple replies; the rendered pager belongs only to the latest turn.
      expect(fixture.model.selectReply(older.id, 1), isFalse);
      expect(fixture.messageFor(older.id).replyControls, isNull);
      expect(fixture.model.turns.first.selectedReply, 1);

      final latest = fixture.latestMessage;
      expect(latest.replyControls!.previous, isNull);
      expect(latest.replyControls!.next, isNotNull);
      final previous = _latestIconButton(mode, '上一个备选回复');
      expect(previous, findsOneWidget);
      final previousButton = tester.widget<IconButton>(previous);
      expect(previousButton.onPressed, isNull);
      final next = _latestIconButton(mode, '下一个备选回复');
      expect(next, findsOneWidget);
      expect(tester.widget<IconButton>(next).onPressed, isNotNull);
      await tester.tap(next);
      await _settle(tester);
      await tester.tap(next);
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 2);
      _expectCurrentBody(fixture, '最新版本丙');
      expect(fixture.latestMessage.replyControls!.previous, isNotNull);
      expect(fixture.latestMessage.replyControls!.next, isNull);
      final nextButton = tester.widget<IconButton>(next);
      expect(nextButton.onPressed, isNull);

      await tester.tap(previous);
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 1);
      _expectCurrentBody(fixture, '最新版本乙');
      await tester.tap(next);
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 2);
      _expectCurrentBody(fixture, '最新版本丙');
      expect(tester.widget<IconButton>(next).onPressed, isNull);

      expect(fixture.model.regenerateLast(), isTrue);
      await tester.pumpAndSettle();
      expect(fixture.model.busy, isTrue);
      expect(fixture.transport.calls, hasLength(1));
      expect(fixture.latestMessage.replyControls, isNull);
      expect(_iconButton('上一个备选回复'), findsNothing);
      expect(_iconButton('下一个备选回复'), findsNothing);
      fixture.model.stop();
      await _settle(tester);
      expect(fixture.model.busy, isFalse);
      expect(fixture.model.turns.last.selectedReply, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${mode.name} 回复菜单重新生成和删除针对当前版本，窄屏操作可滚动到达', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode);
      await fixture.mount(tester, narrow: true);
      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(_latestIconButton(mode, '消息操作'));
      } else {
        await tester.longPress(find.text('最新版本甲'));
      }
      await _settle(tester);
      final sheet = find.byType(MessageContextSheet);
      expect(sheet, findsOneWidget);
      expect(tester.widget<MessageContextSheet>(sheet).preview, '最新版本甲');
      final scroll = find.descendant(of: sheet, matching: find.byType(Scrollable)).first;
      expect(tester.state<ScrollableState>(scroll).position.maxScrollExtent, greaterThan(0));
      final regenerate = find.descendant(of: sheet, matching: find.text('重新生成'));
      await tester.ensureVisible(regenerate);
      await tester.pumpAndSettle();
      await tester.tap(regenerate);
      await tester.pumpAndSettle();
      expect(fixture.transport.calls, hasLength(1));
      expect(fixture.transport.calls.single.messages.last.content, '最新问题');
      expect(fixture.transport.calls.single.messages.any((message) => message.content == '最新版本甲'), isFalse);
      // Regeneration appends a selected alternative while the earlier reply
      // remains the prompt source; completing it makes that alternative current.
      expect(fixture.model.turns.last.selectedReply, 3);
      final call = fixture.transport.calls.single;
      call.text('新生成版本');
      call.finish();
      await _settle(tester);
      expect(fixture.model.turns.last.assistantText, '新生成版本');
      _expectCurrentBody(fixture, '新生成版本');
      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(_latestIconButton(mode, '消息操作'));
      } else {
        await tester.longPress(find.text('新生成版本'));
      }
      await _settle(tester);
      final deleteReply = find.descendant(
        of: find.byType(MessageContextSheet),
        matching: find.text('删除当前版本'),
      );
      await tester.ensureVisible(deleteReply);
      await tester.pumpAndSettle();
      await tester.tap(deleteReply);
      await _settle(tester);
      expect(find.text('删除当前版本？'), findsOneWidget);
      final dialogDelete = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('删除'),
      );
      await tester.tap(dialogDelete);
      await _settle(tester);
      expect(fixture.model.turns.last.replies, hasLength(3));
      expect(fixture.model.turns.last.selectedReply, 2);
      expect(fixture.model.turns.last.assistantText, '最新版本丙');
      _expectCurrentBody(fixture, '最新版本丙');
      expect(tester.takeException(), isNull);
    });

    testWidgets('${mode.name} 旧目标菜单确认和旧分页回调在回复或会话改变后不作用于新状态', (tester) async {
      final fixture = ChatInteractionFixture(mode: mode);
      await fixture.mount(tester);
      final staleMessage = fixture.latestMessage;
      final staleNext = staleMessage.replyControls!.next!;
      final staleTarget = fixture.model.captureMessage(
        ChatMessagePart.assistant,
        'latest',
      );
      expect(staleTarget, isNotNull);
      expect(fixture.model.isMessageCurrent(staleTarget!), isTrue);
      staleNext();
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 1);
      expect(fixture.model.isMessageCurrent(staleTarget), isFalse);
      staleNext();
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 1);

      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(_latestIconButton(mode, '消息操作'));
      } else {
        await tester.longPress(find.text('最新版本乙'));
      }
      await _settle(tester);
      final deleteReply = find.descendant(
        of: find.byType(MessageContextSheet),
        matching: find.text('删除当前版本'),
      );
      await tester.ensureVisible(deleteReply);
      await tester.pumpAndSettle();
      await tester.tap(deleteReply);
      await _settle(tester);
      expect(find.text('删除当前版本？'), findsOneWidget);
      fixture.model.selectReply('latest', 2);
      await _settle(tester);
      expect(fixture.model.turns.last.replies, hasLength(3));
      expect(fixture.model.turns.last.selectedReply, 2);
      staleNext();
      await _settle(tester);
      expect(fixture.model.turns.last.selectedReply, 2);
      fixture.model.openSession(ChatInteractionFixture.secondSession);
      await _settle(tester);
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('删除'),
      ));
      await _settle(tester);
      expect(fixture.model.sessionId, ChatInteractionFixture.secondSession);
      expect(fixture.model.turns.single.replies, hasLength(3));
      expect(fixture.model.turns.single.selectedReply, 0);
      expect(fixture.model.turns.single.assistantText, '另一会话版本甲');
      staleNext();
      await _settle(tester);
      expect(fixture.model.turns.single.selectedReply, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
