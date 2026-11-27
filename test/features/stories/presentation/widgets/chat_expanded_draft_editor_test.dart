// 覆盖三布局展开草稿的输入法节点、原文编辑入口和返回保留，不运行设备操作。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_expanded_draft_editor.dart';

void main() {
  for (final mode in NyxLayoutMode.values) {
    testWidgets('${mode.name}: expand, close and back retain live IME editor', (tester) async {
      final draft = TextEditingController();
      final submissions = <String>[];
      var edits = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk.copyWith(layoutMode: mode)),
        home: Scaffold(body: ChatConversation(
          key: const ValueKey('session'),
          header: const SizedBox(height: 48),
          messages: [ChatDialogueMessage(body: '原文', isUser: false, onEdit: () => edits++)],
          emptyState: const SizedBox.shrink(),
          onOpenActions: () {},
          draftController: draft,
          allowExpand: true,
          onSubmit: (text) { submissions.add(text); return false; },
        )),
      ));
      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(find.widgetWithText(TextButton, '回复'));
        await tester.pump();
      }
      await tester.showKeyboard(find.byType(TextField));
      const initial = TextEditingValue(
        text: '第一行\n正在组合的输入\n第三行',
        selection: TextSelection(baseOffset: 5, extentOffset: 8),
        composing: TextRange(start: 4, end: 11),
      );
      tester.testTextInput.updateEditingValue(initial);
      await tester.pump();
      final original = tester.state<EditableTextState>(find.byType(EditableText));
      await tester.tap(find.byTooltip('展开草稿编辑器'));
      await tester.pump();
      expect(find.byType(ChatExpandedDraftEditor), findsOneWidget);
      expect(tester.state(find.byType(EditableText)), same(original));
      expect(draft.value, initial);
      expect(submissions, isEmpty);
      expect(tester.widget<TextField>(find.byType(TextField)).textInputAction, TextInputAction.newline);
      await tester.tap(find.byTooltip('收起编辑器'));
      await tester.pump();
      expect(tester.state(find.byType(EditableText)), same(original));
      expect(draft.value, initial);
      await tester.tap(find.byTooltip('展开草稿编辑器'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(ChatExpandedDraftEditor), findsNothing);
      expect(draft.value, initial);
      expect(submissions, isEmpty);
      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(find.byTooltip('编辑消息'));
        expect(edits, 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      draft.dispose();
    });
  }
}
