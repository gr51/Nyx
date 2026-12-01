// 验证三种聊天布局的开场白选择、草稿输入状态、取消操作与开始聊天后的锁定。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_greeting_picker.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'greeting-page',
  name: '青禾',
  description: '',
  tags: [],
  openingMessage: '默认 {{char}}',
  alternateGreetings: ['你好，{{user}}。', ''],
);

void main() {
  late MemoryChatSessionRepository sessions;
  late MemoryChatGenerationRepository transport;

  Future<void> launch(
    WidgetTester tester, {
    NyxLayoutMode mode = NyxLayoutMode.bubble,
    double scale = 1,
  }) async {
    sessions = MemoryChatSessionRepository();
    transport = MemoryChatGenerationRepository();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await transport.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: ChatPage(
          initialCharacter: _card,
          appearanceDefaults: (
            mode: ThemeMode.light,
            lightPreset: NyxTheme.paperInk,
            darkPreset: NyxTheme.darkStar,
            layout: mode,
            readingSize: nyxDefaultReadingSize,
            background: AppearanceBackground.plain,
            backgroundDim: 0.0,
            backgroundBlur: 0.0,
            bubbleRadius: 18.0,
            bubbleBlur: 0.0,
            bubbleMaxWidth: 310.0,
            messageSpacing: 12.0,
            bubbleAlignment: BubbleAlignment.bySpeaker,
            showAvatar: false,
            showName: true,
            lineHeight: null,
            readingFont: ReadingFont.system,
          ),
          connectionRepository: MemoryModelConnectionRepository()
            ..connection = const ModelConnection(
              baseUrl: 'https://example.invalid/v1',
              apiKey: 'synthetic',
              modelId: 'test-model',
            ),
          generationRepository: transport,
          sessionRepository: sessions,
          onOpenHistory: () {},
          onOpenSessionContext: () {},
          onOpenCharacters: () async => null,
          onOpenStudio: () {},
          onOpenComposerActions: () {},
          onOpenImport: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final mode in NyxLayoutMode.values) {
    testWidgets(
      '$mode picker preserves IME draft and saves selected raw greeting',
      (tester) async {
        await launch(tester, mode: mode);
        final controller = tester
            .widget<ChatConversation>(find.byType(ChatConversation))
            .draftController!;
        const draft = TextEditingValue(
          text: '草稿输入中',
          selection: TextSelection(baseOffset: 1, extentOffset: 3),
          composing: TextRange(start: 2, end: 4),
        );
        controller.value = draft;
        await tester.pump();
        final id = sessions.records.keys.single;
        await tester.tap(find.byKey(const Key('chat-greeting-picker')));
        await tester.pumpAndSettle();
        expect(find.text('选择开场白'), findsOneWidget);
        expect(find.text('你好，User。'), findsOneWidget);
        await tester.tap(find.byKey(const Key('chat-greeting-choice:1')));
        await tester.pumpAndSettle();
        expect(find.byType(ChatGreetingPicker), findsNothing);
        expect(find.text('你好，User。'), findsOneWidget);
        expect(controller.value, draft);
        expect(sessions.records.keys, [id]);
        expect(sessions.records[id]!.opening, '你好，{{user}}。');
        expect(sessions.records[id]!.draft, draft.text);
        expect(sessions.records[id]!.turns, isEmpty);
        expect(transport.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'dismissing picker does not change greeting or write the session',
    (tester) async {
      await launch(tester);
      final attempts = sessions.saveAttempts;
      await tester.tap(find.byKey(const Key('chat-greeting-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭开场白选择'));
      await tester.pumpAndSettle();
      expect(find.text('默认 青禾'), findsOneWidget);
      expect(sessions.saveAttempts, attempts);
      expect(transport.calls, isEmpty);
    },
  );

  testWidgets(
    'blank opening and large text remain usable, sending removes choice',
    (tester) async {
      await launch(tester, scale: 2);
      await tester.tap(find.byKey(const Key('chat-greeting-picker')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('chat-greeting-choice:2')),
      );
      await tester.tap(find.byKey(const Key('chat-greeting-choice:2')));
      await tester.pumpAndSettle();
      expect(sessions.records.values.single.opening, isEmpty);
      final controller = tester
          .widget<ChatConversation>(find.byType(ChatConversation))
          .draftController!;
      controller.text = '继续';
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-greeting-picker')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('custom opening has no misleading zero index label', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatGreetingButton(index: -1, count: 3, onPressed: () {}),
        ),
      ),
    );
    expect(find.text('选择开场白'), findsOneWidget);
    expect(find.textContaining('0 /'), findsNothing);
  });
}
