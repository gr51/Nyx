// 验证各聊天排版编辑原文、取消、校验和保存重试，不影响正在输入的草稿。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_composer.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_message_editor.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  late MemoryChatSessionRepository sessions;
  late MemoryChatGenerationRepository generation;
  late MemoryResourceCatalogRepository resources;

  setUp(() {
    sessions = MemoryChatSessionRepository();
    generation = MemoryChatGenerationRepository();
    resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        regexRules: [
          RegexRule(
            id: 'display',
            name: 'Display',
            pattern: '/original/g',
            replacement: 'shown',
            scope: RegexScope.display,
            placements: const [
              RegexPlacement.userInput,
              RegexPlacement.aiOutput,
            ],
          ),
          RegexRule(
            id: 'edit',
            name: 'Edit',
            pattern: '/revised/g',
            replacement: 'persisted',
            runOnEdit: true,
            placements: const [
              RegexPlacement.userInput,
              RegexPlacement.aiOutput,
            ],
          ),
        ],
      ),
    );
  });

  Future<void> mount(
    WidgetTester tester, {
    ChatAppearanceLayout layout = ChatAppearanceLayout.bubble,
    ChatAppearanceMode? mode,
  }) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final snapshot = messageEditSnapshot(
      layout: layout,
      mode: mode,
      ruleIds: ['display', 'edit'],
    );
    sessions.records[snapshot.id] = snapshot;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatPage(
          initialCharacter: editCharacter,
          connectionRepository: MemoryModelConnectionRepository(),
          generationRepository: generation,
          sessionRepository: sessions,
          resourceRepository: resources,
          regexMatcher: InlineRegexMatcher(),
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

  final field = find.byKey(const Key('chat-message-edit-text'));
  final save = find.byKey(const Key('chat-message-edit-save'));
  Future<void> edit(WidgetTester tester, String shown) async {
    await tester.ensureVisible(find.text(shown));
    await tester.longPress(find.text(shown));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
  }

  for (final layout in [
    ChatAppearanceLayout.bubble,
    ChatAppearanceLayout.novel,
  ]) {
    testWidgets(
      '$layout edits raw text and preserves composer through cancel/save',
      (tester) async {
        await mount(tester, layout: layout);
        final composer = tester
            .widget<ChatComposer>(find.byType(ChatComposer))
            .controller;
        const draft = TextEditingValue(
          text: 'unfinished draft',
          selection: TextSelection(baseOffset: 2, extentOffset: 7),
          composing: TextRange(start: 2, end: 7),
        );
        composer.value = draft;
        await tester.pump();
        await edit(tester, 'shown user');
        expect(
          tester.widget<TextField>(field).controller!.text,
          'original user',
        );
        await tester.enterText(field, 'cancel this');
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          sessions.records.values.single.turns.single.userText,
          'original user',
        );
        expect(composer.value, draft);
        await edit(tester, 'shown user');
        await tester.enterText(field, 'revised\nquestion');
        await tester.testTextInput.receiveAction(TextInputAction.newline);
        await tester.pump();
        expect(find.byType(ChatMessageEditor), findsOneWidget);
        expect(generation.calls, isEmpty);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.byType(ChatMessageEditor), findsNothing);
        expect(find.text('persisted\nquestion'), findsOneWidget);
        expect(
          sessions.records.values.single.turns.single.userText,
          'persisted\nquestion',
        );
        expect(composer.value, draft);
        await edit(tester, 'shown reply');
        await tester.enterText(field, 'revised answer');
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(
          sessions.records.values.single.turns.single.assistantText,
          'persisted answer',
        );
        expect(composer.value, draft);
        expect(generation.calls, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('editor keeps the session theme without changing app defaults', (
    tester,
  ) async {
    await mount(tester, mode: ChatAppearanceMode.dark);
    await edit(tester, 'shown reply');
    expect(
      Theme.of(tester.element(find.byType(ChatMessageEditor))).brightness,
      Brightness.dark,
    );
    expect(
      Theme.of(tester.element(find.byType(ChatPage))).brightness,
      Brightness.light,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      sessions.records.values.single.appearanceOverrides!.mode,
      ChatAppearanceMode.dark,
    );
    expect(generation.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('opening editor uses raw macros and rejects blank content', (
    tester,
  ) async {
    await mount(tester);
    await edit(tester, 'Hello Synthetic');
    expect(tester.widget<TextField>(field).controller!.text, 'Hello {{char}}');
    await tester.enterText(field, ' \n ');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('正文不能为空、过长或包含无效字符'), findsOneWidget);
    expect(sessions.records.values.single.opening, 'Hello {{char}}');
    await tester.enterText(field, 'revised {{char}}');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('persisted Synthetic'), findsOneWidget);
    expect(sessions.records.values.single.opening, 'persisted {{char}}');
    expect(
      sessions.records.values.single.character.openingMessage,
      'Hello {{char}}',
    );
    expect(generation.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'failed edit save uses the session retry without losing the change',
    (tester) async {
      await mount(tester);
      sessions.failSave = true;
      await edit(tester, 'shown reply');
      await tester.enterText(field, 'revised answer');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(ChatMessageEditor), findsNothing);
      expect(find.text('persisted answer'), findsOneWidget);
      expect(find.text('保存失败'), findsOneWidget);
      expect(
        sessions.records.values.single.turns.single.assistantText,
        'original reply',
      );
      sessions.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(find.text('保存失败'), findsNothing);
      expect(
        sessions.records.values.single.turns.single.assistantText,
        'persisted answer',
      );
      expect(generation.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('galgame stage and backlog edit their corresponding messages', (
    tester,
  ) async {
    await mount(tester, layout: ChatAppearanceLayout.galgame);
    await tester.tap(find.byTooltip('编辑消息'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'original reply');
    await tester.enterText(field, 'revised answer');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      sessions.records.values.single.turns.single.assistantText,
      'persisted answer',
    );
    await tester.tap(find.text('对话履历'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '编辑消息').at(1));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'original user');
    await tester.enterText(field, 'revised question');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      sessions.records.values.single.turns.single.userText,
      'persisted question',
    );
    expect(generation.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
