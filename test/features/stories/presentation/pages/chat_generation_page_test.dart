// 验证真实聊天页面的生成、切换与排版行为，使用内存会话仓库隔离平台存储。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_model_picker.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_transcript.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';

import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/memory_character_repository.dart';
import '../../../../support/memory_persona_repository.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

Finder _turnMessages(String role) => find.byWidgetPredicate(
  (widget) =>
      widget is ChatDialogueMessage &&
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('$role:turn-'),
);

const card = CharacterCard(
  id: 'page-a',
  name: '合成角色 A',
  description: '合成描述',
  personality: '合成人格',
  scenario: '合成场景',
  tags: [],
  openingMessage: '合成开场白',
);
const other = CharacterCard(
  id: 'page-b',
  name: '合成角色 B',
  description: 'B 描述',
  tags: [],
  openingMessage: 'B 开场白',
);
const connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'test-model',
);

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late ValueNotifier<NyxLayoutMode> layout;
  var configured = 0;
  setUp(() {
    connections = MemoryModelConnectionRepository()..connection = connection;
    transport = MemoryChatGenerationRepository();
    layout = ValueNotifier(NyxLayoutMode.bubble);
    configured = 0;
  });

  Future<void> launch(
    WidgetTester tester, {
    bool narrow = false,
    Future<CharacterCard?> Function()? choose,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = narrow
        ? const Size(320, 640)
        : const Size(360, 800);
    tester.platformDispatcher.textScaleFactorTestValue = narrow ? 2 : 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await transport.dispose();
      layout.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(
      ValueListenableBuilder<NyxLayoutMode>(
        valueListenable: layout,
        builder: (_, mode, child) => MaterialApp(
          theme: buildNyxTheme(NyxTheme.paperInk.copyWith(layoutMode: mode)),
          themeAnimationDuration: Duration.zero,
          home: child,
        ),
        child: ChatPage(
          initialCharacter: card,
          connectionRepository: connections,
          generationRepository: transport,
          sessionRepository: MemoryChatSessionRepository(),
          tableRepository: _EmptyTables(),
          ruleRepository: _EmptyRules(),
          resourceRepository: MemoryResourceCatalogRepository(),
          characterRepository: MemoryCharacterRepository(),
          personaRepository: MemoryPersonaRepository(),
          onOpenHistory: () {},
          onOpenSessionContext: () {},
          onOpenCharacters: choose ?? () async => null,
          onOpenStudio: () {},
          onOpenAppearance: () {},
          onOpenModelSettings: () {
            configured++;
          },
          onOpenPresets: () {},
          onOpenPlugins: () {},
          onOpenLorebooks: () {},
          onOpenRegex: () {},
          onOpenComposerActions: () {},
          onOpenImport: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('普通会话不为空握手挂载隐藏 JS WebView', (tester) async {
    await launch(tester);
    expect(find.text(card.openingMessage), findsOneWidget);
    expect(find.byType(AndroidView), findsNothing);
  });

  Future<void> typeAndSend(WidgetTester tester, String text) async {
    if (layout.value == NyxLayoutMode.galgame &&
        find.byType(TextField).evaluate().isEmpty) {
      await tester.tap(find.widgetWithText(TextButton, '回复'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(); // Rebuild the controller-listening send button.
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
  }

  for (final mode in NyxLayoutMode.values) {
    testWidgets(
      '${mode.name}: streaming/stop/retry works at 320dp and 2x text',
      (tester) async {
        layout.value = mode;
        await launch(tester, narrow: true);
        expect(connections.loadAttempts, 0);
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        await typeAndSend(tester, '合成问题');
        expect(transport.calls, hasLength(1));
        final call = transport.calls.single;
        call.text('一段');
        await tester.pumpAndSettle();
        call.text('回复');
        await tester.pumpAndSettle();
        expect(find.text('一段回复'), findsOneWidget);
        final stop = mode == NyxLayoutMode.galgame
            ? find.widgetWithText(TextButton, '停止生成')
            : find.byTooltip('停止生成');
        await tester.ensureVisible(stop);
        await tester.pumpAndSettle();
        expect(stop.hitTestable(), findsOneWidget);
        await tester.tap(stop);
        await tester.pumpAndSettle();
        expect(call.cancellations, greaterThan(0));
        final retry = find.widgetWithText(TextButton, '重试原消息');
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(transport.calls, hasLength(2));
        transport.calls.last.text('重试完成');
        transport.calls.last.finish();
        await tester.pumpAndSettle();
        expect(find.text('重试完成'), findsOneWidget);
        if (mode != NyxLayoutMode.galgame) {
          expect(_turnMessages('assistant'), findsOneWidget);
          // 2x 字号下用户气泡在视口上方，滚动到它确认原消息仍在记录中。
          final transcript = find.descendant(
            of: find.byType(ChatTranscript),
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            find.text('合成问题'),
            -160,
            scrollable: transcript.first,
          );
          await tester.pumpAndSettle();
          expect(find.text('合成问题'), findsOneWidget);
        } else {
          expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '继续剧情'))
                .onPressed,
            isNotNull,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'missing connection and auth failure preserve input and expose configuration',
    (tester) async {
      connections.connection = null;
      await launch(tester);
      await typeAndSend(tester, '保留输入');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '保留输入',
      );
      expect(transport.calls, isEmpty);
      await tester.ensureVisible(find.text('配置模型'));
      await tester.tap(find.text('配置模型'));
      await tester.pumpAndSettle();
      expect(configured, 0);
      expect(find.byType(ChatModelPicker), findsOneWidget);
      await tester.tap(find.byKey(const Key('model-picker-close')));
      await tester.pumpAndSettle();
      connections.connection = connection;
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '新草稿');
      transport.calls.last.fail(
        const ChatFailure(ChatFailureKind.authentication),
      );
      await tester.pumpAndSettle();
      expect(find.text('认证失败。检查 API Key 和模型权限后重试。'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '新草稿',
      );
      final retry = find.widgetWithText(TextButton, '重试原消息');
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '新草稿',
      );
      expect(_turnMessages('user'), findsOneWidget);
      expect(transport.calls.last.messages.last.content, '保留输入');
      transport.calls.last.text('原消息重试完成');
      transport.calls.last.finish();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(transport.calls, hasLength(3));
      expect(transport.calls.last.messages.last.content, '新草稿');
      expect(_turnMessages('user'), findsNWidgets(2));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets(
    'layout changes retain stable reply and new draft during streaming',
    (tester) async {
      await launch(tester);
      await typeAndSend(tester, '问题');
      transport.calls.single.text('逐步');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '下条草稿');
      layout.value = NyxLayoutMode.novel;
      await tester.pumpAndSettle();
      expect(_turnMessages('assistant'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '下条草稿',
      );
      layout.value = NyxLayoutMode.galgame;
      await tester.pumpAndSettle();
      transport.calls.single.text('更新');
      await tester.pumpAndSettle();
      expect(find.text('逐步更新'), findsOneWidget);
      if (find.byType(TextField).evaluate().isEmpty) {
        await tester.tap(find.widgetWithText(TextButton, '回复'));
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '下条草稿',
      );
      transport.calls.single.finish();
      await tester.pumpAndSettle();
      layout.value = NyxLayoutMode.bubble;
      await tester.pumpAndSettle();
      expect(find.text('逐步更新'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '下条草稿',
      );
    },
  );

  testWidgets(
    'switching roles through real drawer navigation isolates streams and drafts',
    (tester) async {
      CharacterCard? selection = other;
      await launch(tester, choose: () async => selection);
      await typeAndSend(tester, 'A 问题');
      final old = transport.calls.single;
      Future<void> select() async {
        await tester.tap(find.byTooltip('打开对话抽屉'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
        await tester.pumpAndSettle();
      }

      await select();
      old.text('旧结果');
      await tester.pumpAndSettle();
      expect(find.text('B 开场白'), findsOneWidget);
      expect(find.text('A 问题'), findsNothing);
      await tester.enterText(find.byType(TextField), 'B 草稿');
      selection = null;
      await select();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'B 草稿',
      );
      selection = card;
      await select();
      expect(find.text('合成开场白'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'A 问题',
      );
      expect(find.text('旧结果'), findsNothing);
      expect(transport.calls, hasLength(1));
    },
  );

  testWidgets('主动发送返回当前回合，而草稿编辑保留上翻阅读位置', (tester) async {
    await launch(tester);
    await typeAndSend(tester, '第一轮问题');
    transport.calls.single.text(List.filled(60, '已完成的长回复').join('\n'));
    transport.calls.single.finish();
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byType(ChatTranscript),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scrollable, const Offset(0, 450));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(scrollable).position;
    final before = position.pixels;
    expect(position.extentAfter, greaterThan(48));
    await tester.enterText(find.byType(TextField), '主动继续对话');
    await tester.pumpAndSettle();
    expect(position.pixels, before);
    expect(find.text('回到最新'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(transport.calls, hasLength(2));
    expect(position.extentAfter, lessThanOrEqualTo(1));
    expect(find.text('主动继续对话').hitTestable(), findsOneWidget);
    expect(find.text('回到最新'), findsNothing);
    transport.calls.last.text('最新回复');
    await tester.pumpAndSettle();
    expect(find.text('最新回复').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader scrolling upward is not pulled back by a delta', (
    tester,
  ) async {
    await launch(tester);
    await typeAndSend(tester, '长回复');
    transport.calls.single.text(List.filled(60, '滚动内容').join('\n'));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byType(ChatTranscript),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scrollable, const Offset(0, 450));
    await tester.pumpAndSettle();
    final state = tester.state<ScrollableState>(scrollable);
    final before = state.position.pixels;
    expect(state.position.extentAfter, greaterThan(48));
    transport.calls.single.text('\n新的末尾');
    await tester.pumpAndSettle();
    expect(state.position.pixels, before);
    expect(find.byType(ChatDialogueMessage), findsWidgets);
    expect(find.text('回到最新').hitTestable(), findsOneWidget);
    await tester.tap(find.text('回到最新'));
    await tester.pumpAndSettle();
    expect(state.position.extentAfter, lessThanOrEqualTo(1));
    expect(find.text('回到最新'), findsNothing);
    transport.calls.single.text('\n跟随的新片段');
    await tester.pumpAndSettle();
    expect(state.position.extentAfter, lessThanOrEqualTo(1));
  });
}

final class _EmptyTables implements TableRepository {
  @override
  Future<List<TableDocument>> listTables(String sessionId) async => const [];

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) =>
      const Stream.empty();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _EmptyRules implements RuleRepository {
  @override
  Future<StoredRulePack?> loadPack(String sessionId) async => null;

  @override
  Stream<StoredRulePack> watchChanges(String sessionId) => const Stream.empty();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
