// 验证编辑器保存等待、返回保护、错误保留输入和重试交互。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_message_edit.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_settings_token.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_message_editor.dart';

void main() {
  testWidgets(
    'pending save blocks duplicate submission, cancel and back; retry keeps input',
    (tester) async {
      final pending = Completer<ChatMessageEditResult>();
      final submitted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => ChatMessageEditor(
                    edit: const ChatMessageEdit(
                      settings: ChatSessionSettingsToken(
                        sessionId: 'session',
                        epoch: 1,
                      ),
                      generation: 0,
                      part: ChatMessagePart.user,
                      original: 'original',
                    ),
                    onSave: (text) {
                      submitted.add(text);
                      return submitted.length == 1
                          ? pending.future
                          : Future.value(ChatMessageEditResult.saved);
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('chat-message-edit-text'));
      final save = find.byKey(const Key('chat-message-edit-save'));
      await tester.enterText(field, 'keep my edit');
      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      expect(submitted, ['keep my edit']);
      expect(tester.widget<TextButton>(save).onPressed, isNull);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '取消'))
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ChatMessageEditor), findsOneWidget);
      pending.complete(ChatMessageEditResult.regexFailed);
      await tester.pumpAndSettle();
      expect(find.text('正则处理失败，请检查会话规则后重试'), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, 'keep my edit');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(submitted, ['keep my edit', 'keep my edit']);
      expect(find.byType(ChatMessageEditor), findsNothing);
    },
  );
}
