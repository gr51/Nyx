// 验证聊天页侧栏的人设入口：只为当前会话选择引用，返回工坊后的修改即时生效。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_persona_picker.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_persona_repository.dart';

const _card = CharacterCard(
  id: 'persona-page',
  name: '青禾',
  description: '',
  tags: [],
  openingMessage: '{{user}}，你来了。',
);
const _traveler = Persona(id: 'traveler', name: '旅人');
const _scholar = Persona(id: 'scholar', name: '学者');
const _tile = Key('current-session-persona');

void main() {
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository sessions;
  late MemoryPersonaRepository personas;

  setUp(() {
    transport = MemoryChatGenerationRepository();
    sessions = MemoryChatSessionRepository();
    personas = MemoryPersonaRepository(
      PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      ),
    );
  });

  Future<void> launch(WidgetTester tester, {bool withPersonas = true}) async {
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
        routes: {'/workshop': (_) => const Scaffold(body: Text('workshop'))},
        home: ChatPage(
          initialCharacter: _card,
          connectionRepository: MemoryModelConnectionRepository()
            ..connection = const ModelConnection(
              baseUrl: 'https://example.invalid/v1',
              apiKey: 'synthetic',
              modelId: 'test-model',
            ),
          generationRepository: transport,
          sessionRepository: sessions,
          personaRepository: withPersonas ? personas : null,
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

  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
  }

  ({String title, String value, String? note}) tile(WidgetTester tester) {
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: find.byKey(_tile), matching: find.byType(Text)),
        )
        .map((text) => text.data!)
        .toList();
    return (
      title: texts.first,
      value: texts.last,
      note: texts.length > 2 ? texts[texts.length - 2] : null,
    );
  }

  testWidgets('the drawer chooses a persona for this conversation only', (
    tester,
  ) async {
    await launch(tester);
    expect(find.text('旅人，你来了。'), findsOneWidget);

    await openDrawer(tester);
    expect(tile(tester), (title: '人设', value: '旅人', note: null));
    await tester.tap(find.byKey(_tile));
    await tester.pumpAndSettle();

    expect(find.text('本会话的人设'), findsOneWidget);
    // Choosing is all this sheet does; editing stays in the workshop.
    expect(find.text('新建'), findsNothing);
    expect(find.text('编辑'), findsNothing);
    final picker = find.byType(ChatPersonaPicker);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('chat-persona-use-default')))
          .selected,
      isTrue,
    );
    await tester.tap(find.descendant(of: picker, matching: find.text('学者')));
    await tester.pumpAndSettle();

    expect(picker, findsNothing);
    expect(find.text('学者，你来了。'), findsOneWidget);
    expect(personas.saves, 0);
    await openDrawer(tester);
    expect(tile(tester), (title: '人设', value: '学者', note: '仅此会话'));

    await tester.tap(find.byKey(_tile));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-persona-use-default')));
    await tester.pumpAndSettle();
    expect(find.text('旅人，你来了。'), findsOneWidget);
    expect(personas.saves, 0);
  });

  testWidgets('personas edited elsewhere apply when the chat is shown again', (
    tester,
  ) async {
    await launch(tester);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    navigator.pushNamed('/workshop');
    await tester.pumpAndSettle();
    personas.library = personas.library.withPersona(
      const Persona(id: 'traveler', name: '归人'),
    );
    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.text('归人，你来了。'), findsOneWidget);
  });

  testWidgets('unreadable personas are explained instead of listed', (
    tester,
  ) async {
    await launch(tester);
    personas.loadFailure = PersonaIssue.corrupt;

    await openDrawer(tester);
    await tester.tap(find.byKey(_tile));
    await tester.pumpAndSettle();

    expect(find.text('人设无法读取。到工坊检查人设后重试。'), findsOneWidget);
    expect(find.byKey(const Key('chat-persona-use-default')), findsNothing);
  });

  testWidgets('an empty library says where personas are made', (tester) async {
    personas.library = PersonaLibrary();
    await launch(tester);
    expect(find.text('User，你来了。'), findsOneWidget);

    await openDrawer(tester);
    expect(tile(tester), (title: '人设', value: '未设置人设', note: null));
    await tester.tap(find.byKey(_tile));
    await tester.pumpAndSettle();

    expect(find.text('未设默认人设'), findsOneWidget);
    expect(find.textContaining('到工坊的“人设”新建'), findsOneWidget);
  });

  testWidgets('without personas the drawer has no persona entry', (
    tester,
  ) async {
    await launch(tester, withPersonas: false);

    await openDrawer(tester);

    expect(find.byKey(_tile), findsNothing);
    expect(find.byKey(const Key('current-session-model')), findsOneWidget);
  });
}
