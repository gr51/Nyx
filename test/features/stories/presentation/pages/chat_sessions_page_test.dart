// 验证本机会话侧栏、恢复与新建、保存失败重试和生命周期接线。
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_conversation.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_generation_status.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_history_drawer.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_history_tile.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_session_save_status.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_transcript.dart';
import 'package:nyx/features/stories/presentation/widgets/in_chat_search_bar.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _character = CharacterCard(
  id: 'synthetic-history-card',
  name: '合成历史角色',
  description: '仅用于会话界面测试。',
  tags: [],
  openingMessage: '合成角色开场白',
);
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'synthetic-model',
);

ChatSessionSnapshot _snapshot(
  String id, {
  int day = 1,
  String? title,
  String? reply,
  String draft = '',
  String? customTitle,
}) => ChatSessionSnapshot(
  id: id,
  character: _character,
  opening: _character.openingMessage,
  createdAt: DateTime.utc(2026, 1, day),
  updatedAt: DateTime.utc(2026, 1, day),
  revision: 1,
  draft: draft,
  customTitle: customTitle,
  turns: [
    if (title != null)
      ChatTurn(
        id: 'turn-$id',
        userText: title,
        assistantText: reply ?? '已保存回复',
        status: ChatTurnStatus.complete,
      ),
  ],
);

Finder _tile(String id) => find.byKey(ValueKey('history-session:$id'));
Finder _openTile(String id) => find.byKey(ValueKey('open-session:$id'));
Finder _historyScroll() => find.descendant(
  of: find.byType(ChatHistoryDrawer),
  matching: find.byType(Scrollable),
);

void main() {
  late MemoryChatSessionRepository sessions;
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository generation;
  late ValueNotifier<NyxLayoutMode> layout;

  setUp(() {
    sessions = MemoryChatSessionRepository();
    connections = MemoryModelConnectionRepository()..connection = _connection;
    generation = MemoryChatGenerationRepository();
    layout = ValueNotifier(NyxLayoutMode.bubble);
  });

  Future<void> launch(
    WidgetTester tester, {
    CharacterCard? initialCharacter,
    Future<CharacterCard?> Function()? choose,
    bool narrow = false,
    VoidCallback? onOpenHistory,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = narrow
        ? const Size(320, 640)
        : const Size(360, 800);
    tester.platformDispatcher.textScaleFactorTestValue = narrow ? 2 : 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await generation.dispose();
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
          initialCharacter: initialCharacter,
          connectionRepository: connections,
          generationRepository: generation,
          sessionRepository: sessions,
          tableRepository: _EmptyTables(),
          ruleRepository: _EmptyRules(),
          onOpenHistory: onOpenHistory ?? () {},
          onOpenSessionContext: () {},
          onOpenCharacters: choose ?? () async => null,
          onOpenStudio: () {},
          onOpenAppearance: () {},
          onOpenModelSettings: () {},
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

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(find.byTooltip('打开对话抽屉'));
    await tester.pumpAndSettle();
  }

  Future<void> restart(WidgetTester tester) async {
    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('current-session-restart')));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String id) async {
    await openHistory(tester);
    await tester.scrollUntilVisible(
      _openTile(id),
      160,
      scrollable: _historyScroll(),
    );
    await tester.tap(_openTile(id));
    await tester.pumpAndSettle();
  }

  testWidgets('右侧重新开始只新建一次会话并保留旧会话与草稿', (tester) async {
    final original = _snapshot(
      'restart-source',
      title: '旧提问',
      reply: '旧回答',
      draft: '旧草稿',
    );
    sessions.records[original.id] = original;
    await launch(tester);
    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
    final restart = find.byKey(const Key('current-session-restart'));
    await tester.tap(restart);
    await tester.tap(restart);
    await tester.pumpAndSettle();

    expect(sessions.records, hasLength(2));
    expect(sessions.records[original.id]!.turns.single.assistantText, '旧回答');
    expect(sessions.records[original.id]!.draft, '旧草稿');
    final created = sessions.records.values.singleWhere(
      (record) => record.id != original.id,
    );
    expect(created.opening, _character.openingMessage);
    expect(created.turns, isEmpty);
    expect(created.draft, isEmpty);
    expect(find.text(_character.openingMessage), findsOneWidget);
    expect(find.text('旧回答'), findsNothing);
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索只读当前会话，切换会话清空查询且保留草稿和原文', (tester) async {
    final first = _snapshot(
      'search-first',
      title: '目标提问',
      reply: '目标回答',
      draft: '原始草稿',
    );
    final second = _snapshot(
      'search-second',
      day: 2,
      title: '别的提问',
      reply: '别的回答',
    );
    sessions.records.addAll({first.id: first, second.id: second});
    await launch(tester);
    await open(tester, first.id);
    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('current-session-search')));
    await tester.pumpAndSettle();
    final search = find.descendant(
      of: find.byType(InChatSearchBar),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(search).focusNode?.hasPrimaryFocus, isTrue);
    tester.testTextInput.enterText('目标');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byTooltip('下一个匹配'));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('原始草稿'), findsOneWidget);
    expect(sessions.saveAttempts, 0);

    await open(tester, second.id);
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    expect(find.text('2/2'), findsNothing);
    await tester.enterText(search, '目标');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('无匹配'), findsOneWidget);
    expect(sessions.saveAttempts, 0);
    expect(sessions.records[first.id], same(first));
    expect(sessions.records[second.id], same(second));
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('冷启动恢复最近会话，按时间排序，切换后恢复完整内容与草稿', (tester) async {
    final longTitle = List.filled(12, '完整合成标题').join('，');
    final old = _snapshot(
      'older',
      title: longTitle,
      reply: '旧会话回复',
      draft: '旧草稿',
      // 显式命名保留完整标题，用于核对侧栏工具提示与无障碍语义。
      customTitle: longTitle,
    );
    final latest = _snapshot('latest', day: 2, title: '最近问题', reply: '最近回复');
    sessions.records.addAll({old.id: old, latest.id: latest});
    await launch(tester);
    // 冷启动自动打开最近更新的会话，但不读取连接或生成。
    expect(find.text('最近回复'), findsOneWidget);
    expect(find.text('旧会话回复'), findsNothing);
    expect(connections.loadAttempts, 0);
    expect(generation.calls, isEmpty);
    await openHistory(tester);
    final drawer = tester.widget<ChatHistoryDrawer>(
      find.byType(ChatHistoryDrawer),
    );
    expect(drawer.sessions.map((s) => s.id), ['latest', 'older']);
    expect(drawer.selectedSessionId, 'latest');
    await tester.scrollUntilVisible(
      _openTile('older'),
      160,
      scrollable: _historyScroll(),
    );
    expect(
      find.descendant(
        of: _tile('older'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == '${_character.name}\n$longTitle\n旧会话回复',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(_openTile('older'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatHistoryDrawer), findsNothing);
    expect(find.text(longTitle), findsOneWidget);
    expect(find.text('旧会话回复'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '旧草稿',
    );
    expect(
      tester.widget<ChatConversation>(find.byType(ChatConversation)).key,
      const ValueKey('older'),
    );
    expect(connections.loadAttempts, 0);
    expect(generation.calls, isEmpty);
    await openHistory(tester);
    await tester.scrollUntilVisible(
      _openTile('older'),
      160,
      scrollable: _historyScroll(),
    );
    expect(tester.widget<ChatHistoryTile>(_tile('older')).selected, isTrue);
    final semantics = tester.getSemantics(_openTile('older'));
    expect(semantics.label, '${_character.name}\n$longTitle\n旧会话回复');
    expect(semantics.flagsCollection.isSelected, Tristate.isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已有历史时冷启动恢复最近会话，打开侧栏不自动发送', (tester) async {
    final saved = _snapshot('choose-history', title: '历史问题', draft: '历史草稿');
    sessions.records[saved.id] = saved;
    var opened = 0;
    await launch(tester, narrow: true, onOpenHistory: () => opened++);
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChatConversation>(find.byType(ChatConversation)).key,
      const ValueKey('choose-history'),
    );
    expect(find.text('还没有对话'), findsNothing);
    expect(find.text('选择一段对话'), findsNothing);
    expect(sessions.records, hasLength(1));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '历史草稿',
    );
    await tester.enterText(find.byType(TextField), '未选会话草稿');
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    await openHistory(tester);
    expect(opened, 1);
    expect(find.byType(ChatHistoryDrawer), findsOneWidget);
    expect(
      tester
          .widget<ChatHistoryDrawer>(find.byType(ChatHistoryDrawer))
          .selectedSessionId,
      saved.id,
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isFalse,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChatConversation>(find.byType(ChatConversation)).key,
      const ValueKey('choose-history'),
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '未选会话草稿',
    );
    await openHistory(tester);
    expect(opened, 2);
    expect(generation.calls, isEmpty);
    expect(connections.loadAttempts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('加载失败不能冒充空列表，重读后保留损坏记录警告且不自动发送', (tester) async {
    final loading = Completer<ChatSessionsLoadResult>();
    sessions.loadBarrier = loading.future;
    await launch(tester);
    expect(find.text('正在读取本机对话…'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await openHistory(tester);
    expect(find.text('新建对话'), findsNothing);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '角色'))
          .onPressed,
      isNull,
    );
    loading.completeError(
      const ChatSessionFailure(ChatSessionFailureKind.load),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ChatHistoryDrawer),
        matching: find.text('无法读取本机对话。请重试，原有记录不会被覆盖。'),
      ),
      findsOneWidget,
    );
    expect(find.text('还没有对话'), findsNothing);
    final readable = _snapshot('readable', title: '可读问题');
    sessions.loadBarrier = null;
    sessions.records[readable.id] = readable;
    sessions.hasUnreadableRecords = true;
    await tester.tap(
      find.descendant(
        of: find.byType(ChatHistoryDrawer),
        matching: find.widgetWithText(TextButton, '重新读取'),
      ),
    );
    await tester.pumpAndSettle();
    expect(sessions.loadAttempts, 2);
    expect(
      find.descendant(
        of: find.byType(ChatHistoryDrawer),
        matching: find.text('部分对话无法读取，原文件已保留。仍可打开其他对话。'),
      ),
      findsOneWidget,
    );
    await tester.tap(_openTile('readable'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    expect(find.text('已保存回复'), findsOneWidget);
    expect(generation.calls, isEmpty);
    expect(connections.loadAttempts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同角色新建是独立会话，关闭侧栏后创建并可恢复原草稿', (tester) async {
    final saved = _snapshot('existing', title: '原问题', draft: '原草稿');
    sessions.records[saved.id] = saved;
    await launch(tester);
    await open(tester, saved.id);
    await restart(tester);
    expect(find.byType(ChatHistoryDrawer), findsNothing);
    expect(find.text(_character.openingMessage), findsOneWidget);
    expect(find.text('原问题'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(sessions.records, hasLength(2));
    await tester.enterText(find.byType(TextField), '新会话草稿');
    await openHistory(tester);
    final drawer = tester.widget<ChatHistoryDrawer>(
      find.byType(ChatHistoryDrawer),
    );
    expect(drawer.sessions.map((s) => s.character.id).toSet(), {_character.id});
    expect(drawer.selectedSessionId, isNot(saved.id));
    await tester.tap(_openTile(saved.id));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '原草稿',
    );
    expect(generation.calls, isEmpty);
    // 当前会话侧栏读取一次本地模型选项，但不拉取远端模型或保存配置。
    expect(connections.loadAttempts, 1);
    expect(connections.fetchAttempts, 0);
    expect(connections.saveAttempts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未选角时角色入口先关闭侧栏并显式选角，取消不创建', (tester) async {
    var chooses = 0;
    CharacterCard? selected;
    await launch(
      tester,
      choose: () async {
        chooses++;
        expect(find.byType(ChatHistoryDrawer), findsNothing);
        return selected;
      },
    );
    await openHistory(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
    await tester.pumpAndSettle();
    expect(chooses, 1);
    expect(sessions.records, isEmpty);
    expect(find.text('未选择角色'), findsOneWidget);
    selected = _character;
    await openHistory(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
    await tester.pumpAndSettle();
    expect(chooses, 2);
    expect(sessions.records, hasLength(1));
    expect(find.text(_character.openingMessage), findsOneWidget);
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final mode in NyxLayoutMode.values) {
    testWidgets('${mode.name} 恢复会话后消息和草稿一致，不自动请求模型', (tester) async {
      layout.value = mode;
      final saved = _snapshot(
        'layout',
        title: '恢复问题',
        reply: '恢复回复',
        draft: '恢复草稿',
      );
      sessions.records[saved.id] = saved;
      await launch(tester);
      await open(tester, saved.id);
      expect(find.text('恢复回复'), findsOneWidget);
      if (mode == NyxLayoutMode.galgame) {
        await tester.tap(find.widgetWithText(TextButton, '回复'));
        await tester.pumpAndSettle();
      } else {
        expect(find.text('恢复问题'), findsOneWidget);
      }
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '恢复草稿',
      );
      expect(
        tester.widget<ChatConversation>(find.byType(ChatConversation)).key,
        const ValueKey('layout'),
      );
      expect(generation.calls, isEmpty);
      expect(connections.loadAttempts, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('草稿自动保存全程静默，聊天和侧栏不显示保存状态', (tester) async {
    await launch(tester, initialCharacter: _character);
    final saving = Completer<void>();
    sessions.saveBarrier = saving.future;
    addTearDown(() {
      if (!saving.isCompleted) saving.complete();
    });
    await tester.enterText(find.byType(TextField), '延迟保存草稿');
    await tester.pump();
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    expect(generation.calls, isEmpty);
    saving.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    expect(sessions.records.values.single.draft, '延迟保存草稿');
    await openHistory(tester);
    expect(find.byType(ChatHistoryTile), findsOneWidget);
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发送前保存失败保留输入，重试保存绝不触发生成', (tester) async {
    await launch(tester, initialCharacter: _character);
    sessions.failSave = true;
    await tester.enterText(find.byType(TextField), '未保存问题');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(generation.calls, isEmpty);
    expect(find.text('保存失败'), findsOneWidget);
    expect(find.byType(ChatGenerationStatus), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ChatDialogueMessage && widget.isUser,
      ),
      findsNothing,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '未保存问题',
    );
    final before = sessions.saveAttempts;
    sessions.failSave = false;
    await tester.tap(find.widgetWithText(TextButton, '重试保存'));
    await tester.pumpAndSettle();
    expect(sessions.saveAttempts, greaterThan(before));
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    expect(generation.calls, isEmpty);
    expect(connections.loadAttempts, 1);
    expect(sessions.records.values.single.turns, isEmpty);
    expect(sessions.records.values.single.draft, '未保存问题');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '未保存问题',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('当前和非当前会话的保存失败可见，各自重试不产生回复', (tester) async {
    final saved = _snapshot('inactive', title: '历史问题');
    sessions.records[saved.id] = saved;
    await launch(tester);
    await open(tester, saved.id);
    sessions.failSave = true;
    await tester.enterText(find.byType(TextField), '待保存草稿');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('保存失败'), findsOneWidget);
    await restart(tester);
    expect(find.text('保存失败'), findsOneWidget);
    await openHistory(tester);
    await tester.scrollUntilVisible(
      _tile('inactive'),
      140,
      scrollable: _historyScroll(),
    );
    expect(tester.widget<ChatHistoryTile>(_tile('inactive')).selected, isFalse);
    expect(
      find.descendant(of: _tile('inactive'), matching: find.text('保存失败')),
      findsOneWidget,
    );
    sessions.failSave = false;
    final before = sessions.saveAttempts;
    await tester.tap(
      find.descendant(
        of: _tile('inactive'),
        matching: find.widgetWithText(TextButton, '重试保存'),
      ),
    );
    await tester.pumpAndSettle();
    expect(sessions.saveAttempts, greaterThan(before));
    expect(
      find.descendant(
        of: _tile('inactive'),
        matching: find.byType(ChatSessionSaveStatus),
      ),
      findsNothing,
    );
    final drawer = tester.widget<ChatHistoryDrawer>(
      find.byType(ChatHistoryDrawer),
    );
    expect(drawer.selectedSessionId, isNot('inactive'));
    expect(
      drawer.sessions
          .singleWhere((s) => s.id == drawer.selectedSessionId)
          .saveFailed,
      isTrue,
    );
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('生成失败和存储失败独立显示，保存恢复不隐式重试生成', (tester) async {
    await launch(tester, initialCharacter: _character);
    await tester.enterText(find.byType(TextField), '双失败问题');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(generation.calls, hasLength(1));
    sessions.failSave = true;
    generation.calls.single.text('部分回复');
    generation.calls.single.fail(
      const ChatFailure(ChatFailureKind.authentication),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatGenerationStatus), findsOneWidget);
    expect(find.text('认证失败。检查 API Key 和模型权限后重试。'), findsOneWidget);
    expect(find.text('保存失败'), findsOneWidget);
    sessions.failSave = false;
    await tester.ensureVisible(find.text('重试保存'));
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(generation.calls, hasLength(1));
    expect(find.byType(ChatSessionSaveStatus), findsNothing);
    expect(find.text('认证失败。检查 API Key 和模型权限后重试。'), findsOneWidget);
    expect(sessions.records.values.single.turns, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  for (final state in [AppLifecycleState.inactive, AppLifecycleState.paused]) {
    testWidgets('$state 会立即保存草稿，页面销毁也保存最后草稿', (tester) async {
      await launch(tester, initialCharacter: _character);
      await tester.enterText(find.byType(TextField), '生命周期草稿');
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      if (state == AppLifecycleState.paused) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }
      await tester.pump();
      await tester.pump();
      expect(sessions.records.values.single.draft, '生命周期草稿');
      if (state == AppLifecycleState.paused) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.enterText(find.byType(TextField), '离开页面草稿');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump();
      expect(sessions.records.values.single.draft, '离开页面草稿');
      expect(generation.calls, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('切换会话重建滚动状态，不沿用上一对话向上阅读的位置', (tester) async {
    final first = _snapshot(
      'first',
      title: '第一条问题',
      reply: List.filled(60, '第一条长回复').join('\n'),
    );
    final second = _snapshot(
      'second',
      day: 2,
      title: '第二条问题',
      reply: List.filled(60, '第二条长回复').join('\n'),
    );
    sessions.records.addAll({first.id: first, second.id: second});
    await launch(tester);
    await open(tester, first.id);
    final transcript = find.descendant(
      of: find.byType(ChatTranscript),
      matching: find.byType(Scrollable),
    );
    await tester.drag(transcript, const Offset(0, 450));
    await tester.pumpAndSettle();
    final oldState = tester.state<ScrollableState>(transcript);
    expect(oldState.position.extentAfter, greaterThan(48));
    await open(tester, second.id);
    final nextState = tester.state<ScrollableState>(transcript);
    expect(nextState, isNot(same(oldState)));
    expect(nextState.position.extentAfter, lessThanOrEqualTo(1));
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp 两倍字号下长标题会话列表可滚动且顶部导航可达', (tester) async {
    for (var i = 1; i <= 12; i++) {
      final longTitle = List.filled(8, '长标题 $i').join('，');
      final saved = _snapshot(
        'narrow-$i',
        day: i,
        title: longTitle,
        reply: '完整预览 $i',
        // 显式命名保留完整标题，用于核对无障碍语义不被截断。
        customTitle: longTitle,
      );
      sessions.records[saved.id] = saved;
    }
    await launch(tester, narrow: true);
    await openHistory(tester);
    expect(find.text('新建对话'), findsNothing);
    for (final label in ['角色', '工坊']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(find.text('智能导入'), findsNothing);
    expect(find.text('聊天文件'), findsNothing);
    await tester.scrollUntilVisible(
      _openTile('narrow-1'),
      140,
      scrollable: _historyScroll(),
    );
    await tester.pumpAndSettle();
    expect(_openTile('narrow-1').hitTestable(), findsOneWidget);
    final fullTitle = sessions.records['narrow-1']!.turns.first.userText;
    expect(
      tester.getSemantics(_openTile('narrow-1')).label,
      contains(fullTitle),
    );
    await tester.tap(_openTile('narrow-1'));
    await tester.pumpAndSettle();
    expect(find.text('完整预览 1'), findsOneWidget);
    expect(find.byType(ChatHistoryDrawer), findsNothing);
    expect(generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未选择模型的恢复入口指向模型或路由且不展示协议标签', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatGenerationStatus(
            failure: ChatFailureKind.notConfigured,
            onConfigure: () => opened = true,
          ),
        ),
      ),
    );
    expect(find.textContaining('选择模型或路由'), findsOneWidget);
    await tester.tap(find.text('配置模型'));
    expect(opened, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatGenerationStatus(
            failure: ChatFailureKind.invalidResponse,
            onConfigure: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('OpenAI'), findsNothing);
    expect(find.textContaining('检查接口地址或更换模型'), findsOneWidget);
  });

  for (final failure in [
    ChatFailureKind.length,
    ChatFailureKind.responseTooLarge,
    ChatFailureKind.contentFilter,
  ]) {
    testWidgets('$failure 提示修改后发送，重试入口仍明确为原消息', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatGenerationStatus(
              failure: failure,
              onConfigure: () {},
              onRetry: () => retried++,
            ),
          ),
        ),
      );
      expect(find.textContaining('后发送。'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '重试'), findsNothing);
      final retry = find.widgetWithText(TextButton, '重试原消息');
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      expect(retried, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('过长请求说明不会声称重启会清除持久化对话', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatGenerationStatus(
            failure: ChatFailureKind.requestTooLarge,
            onConfigure: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('缩短输入'), findsOneWidget);
    expect(find.textContaining('新建对话'), findsOneWidget);
    expect(find.textContaining('关闭并重新打开'), findsNothing);
  });
}

// 页面回归只测试会话行为，显式隔离需要平台通道的 SQLite 仓库。
final class _EmptyTables extends Fake implements TableRepository {
  @override
  Future<List<TableDocument>> listTables(String sessionId) async => const [];

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) =>
      const Stream.empty();
}

final class _EmptyRules extends Fake implements RuleRepository {
  @override
  Future<StoredRulePack?> loadPack(String sessionId) async => null;
}
