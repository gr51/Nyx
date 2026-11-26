// 验证快捷动作面板的格式插入、续写/代写入口，以及消息长按批量选中操作条。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_action_sheet.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_batch_action_bar.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';

void main() {
  testWidgets('ChatActionSheet 在传入回调时启用格式插入、续写与帮我回复', (tester) async {
    var actionTapped = 0;
    var dialogueTapped = 0;
    var continueTapped = 0;
    var impersonateTapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => ChatActionSheet(
                  onInsertAction: () => actionTapped++,
                  onInsertDialogue: () => dialogueTapped++,
                  onContinue: () => continueTapped++,
                  onImpersonate: () => impersonateTapped++,
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    for (final key in const [
      Key('chat-action-insert-action'),
      Key('chat-action-insert-dialogue'),
      Key('chat-action-continue'),
      Key('chat-action-impersonate'),
    ]) {
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    expect(actionTapped, 1);
    expect(dialogueTapped, 1);
    expect(continueTapped, 1);
    expect(impersonateTapped, 1);
  });

  testWidgets('ChatDialogueMessage 长按展示继续生成与批量选中到此楼层，批量条响应动作', (tester) async {
    var continued = 0;
    var selectedToHere = 0;
    var batchHidden = 0;
    var batchCancelled = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: Column(
            children: [
              ChatDialogueMessage(
                body: '你好，冒险者。',
                isUser: false,
                speaker: '艾拉',
                onContinue: () => continued++,
                onSelectToHere: () => selectedToHere++,
              ),
              ChatBatchActionBar(
                selectedCount: 3,
                onHide: () => batchHidden++,
                onFold: () {},
                onRestore: () {},
                onDelete: () {},
                onCancel: () => batchCancelled++,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.longPress(find.text('你好，冒险者。'));
    await tester.pumpAndSettle();
    expect(find.text('继续生成'), findsOneWidget);
    expect(find.text('批量选中到此楼层'), findsOneWidget);

    await tester.tap(find.text('继续生成'));
    await tester.pumpAndSettle();
    expect(continued, 1);

    await tester.longPress(find.text('你好，冒险者。'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('批量选中到此楼层'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量选中到此楼层'));
    await tester.pumpAndSettle();
    expect(selectedToHere, 1);

    await tester.tap(find.byKey(const Key('chat-batch-hide')));
    await tester.tap(find.byKey(const Key('chat-batch-cancel')));
    await tester.pump();
    expect(batchHidden, 1);
    expect(batchCancelled, 1);
  });
}
