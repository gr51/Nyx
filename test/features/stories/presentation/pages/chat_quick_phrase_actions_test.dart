// 验证快捷短语与格式插入动作，均仅编辑草稿并唤起键盘将光标留在符号中间。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

class _ReadOnlyCatalog extends Fake implements ResourceCatalogRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<ResourceCatalogSnapshot> load() async => ResourceCatalogSnapshot(
    quickPhrases: const [
      QuickPhrase(id: 'greeting', name: '问候', actionName: '插入问候', text: '你好'),
      QuickPhrase(id: 'farewell', name: '告别', actionName: '插入告别', text: '再见'),
    ],
  );
}

void main() {
  testWidgets('确认启用的短语可从菜单替换选区，也可从短语页追加；均不发送', (tester) async {
    final connections = MemoryModelConnectionRepository();
    final transport = MemoryChatGenerationRepository();
    final sessions = MemoryChatSessionRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatPage(
          initialCharacter: builtInCharacters.single,
          connectionRepository: connections,
          generationRepository: transport,
          sessionRepository: sessions,
          resourceRepository: _ReadOnlyCatalog(),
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

    Future<void> openQuickPhrases() async {
      await tester.tap(find.byTooltip('打开当前会话侧栏'));
      await tester.pumpAndSettle();
      final drawerScrollable = find.descendant(
        of: find.byType(CurrentSessionDrawer),
        matching: find.byType(Scrollable),
      );
      final more = find.byKey(const Key('current-session-more-resources'));
      await tester.scrollUntilVisible(more, 170, scrollable: drawerScrollable);
      await tester.tap(more);
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(ListTile, '快捷短语');
      await tester.scrollUntilVisible(
        tile,
        170,
        scrollable: drawerScrollable,
      );
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    final choice = find.byKey(const Key('chat-resource-greeting'));
    await openQuickPhrases();
    await tester.tap(choice);
    await tester.tap(find.byTooltip('取消选择'));
    await tester.pumpAndSettle();
    expect(sessions.records.values.single.resources.quickPhraseIds, isEmpty);

    await openQuickPhrases();
    await tester.tap(choice);
    await tester.tap(find.byKey(const Key('chat-resource-confirm')));
    await tester.pumpAndSettle();
    expect(sessions.records.values.single.resources.quickPhraseIds, [
      'greeting',
    ]);

    final draft = tester.widget<TextField>(find.byType(TextField)).controller!;
    draft.value = const TextEditingValue(
      text: 'A草稿Z',
      selection: TextSelection(baseOffset: 3, extentOffset: 1),
    );
    final loadsBeforeAction = connections.loadAttempts;
    await tester.tap(find.byTooltip('快捷动作'));
    await tester.pumpAndSettle();
    expect(find.text('插入告别'), findsNothing);
    await tester.tap(find.text('插入问候'));
    await tester.pumpAndSettle();
    expect(draft.text, 'A你好Z');
    expect(draft.selection, const TextSelection.collapsed(offset: 3));
    expect(connections.loadAttempts, loadsBeforeAction);

    draft.selection = const TextSelection.collapsed(offset: -1);
    await openQuickPhrases();
    final loadsBeforePageAction = connections.loadAttempts;
    expect(find.text('插入告别'), findsNothing);
    await tester.tap(find.text('插入问候'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600)); // Draft checkpoint.
    final stored = sessions.records.values.single;
    expect(draft.text, 'A你好Z你好');
    expect(draft.selection, const TextSelection.collapsed(offset: 6));
    expect(stored.draft, draft.text);
    expect(stored.turns, isEmpty);
    expect(connections.loadAttempts, loadsBeforePageAction);
    expect(transport.calls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await transport.dispose();
  });

  testWidgets('插入动作与插入对话后自动聚焦输入框、请求唤起键盘并将光标留在符号中间', (tester) async {
    final textInputMethods = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.textInput, (call) async {
          textInputMethods.add(call.method);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.textInput, null);
    });

    final connections = MemoryModelConnectionRepository();
    final transport = MemoryChatGenerationRepository();
    final sessions = MemoryChatSessionRepository();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatPage(
          initialCharacter: builtInCharacters.single,
          connectionRepository: connections,
          generationRepository: transport,
          sessionRepository: sessions,
          resourceRepository: _ReadOnlyCatalog(),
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

    final fieldFinder = find.byType(TextField);
    TextField draftField() => tester.widget<TextField>(fieldFinder);

    textInputMethods.clear();
    await tester.tap(find.byTooltip('快捷动作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('插入动作'));
    await tester.pumpAndSettle();

    expect(draftField().controller!.text, '**');
    expect(
      draftField().controller!.selection,
      const TextSelection.collapsed(offset: 1),
    );
    expect(draftField().focusNode!.hasFocus, isTrue);
    expect(textInputMethods, contains('TextInput.show'));

    draftField().controller!.value = const TextEditingValue(
      text: '她抬头',
      selection: TextSelection.collapsed(offset: 3),
    );
    draftField().focusNode!.unfocus();
    await tester.pump();
    textInputMethods.clear();

    await tester.tap(find.byTooltip('快捷动作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('插入对话'));
    await tester.pumpAndSettle();

    expect(draftField().controller!.text, '她抬头「」');
    expect(
      draftField().controller!.selection,
      const TextSelection.collapsed(offset: 4),
    );
    expect(draftField().focusNode!.hasFocus, isTrue);
    expect(textInputMethods, contains('TextInput.show'));

    await tester.pumpWidget(const SizedBox.shrink());
    await transport.dispose();
  });
}
