// 验证快捷动作面板的格式插入、续写/代写入口，以及消息长按批量选中操作条。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/presentation/pages/chat_sampling_page.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_sampling_draft.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_action_sheet.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_batch_action_bar.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_history_tile.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_session_actions.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_transfer_actions.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';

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

  testWidgets('ChatDialogueMessage 长按展示继续生成与全选，对话下方展示复制且批量条无折叠', (
    tester,
  ) async {
    var continued = 0;
    var selectedAll = 0;
    var copied = 0;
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
                onCopy: () => copied++,
                onContinue: () => continued++,
                onSelectToHere: () => selectedAll++,
                onFork: () {},
              ),
              ChatBatchActionBar(
                selectedCount: 3,
                onHide: () => batchHidden++,
                onRestore: () {},
                onDelete: () {},
                onCancel: () => batchCancelled++,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('复制内容'));
    await tester.pump();
    expect(copied, 1);

    await tester.longPress(find.text('你好，冒险者。'));
    await tester.pumpAndSettle();
    expect(find.text('继续生成'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);
    expect(find.text('创建分支'), findsOneWidget);
    expect(find.text('折叠'), findsNothing);
    expect(find.text('批量选中到此楼层'), findsNothing);
    expect(find.text('从当前回复创建分支'), findsNothing);

    await tester.tap(find.text('继续生成'));
    await tester.pumpAndSettle();
    expect(continued, 1);

    await tester.longPress(find.text('你好，冒险者。'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(selectedAll, 1);

    expect(find.byKey(const Key('chat-batch-fold')), findsNothing);
    await tester.tap(find.byKey(const Key('chat-batch-hide')));
    await tester.tap(find.byKey(const Key('chat-batch-cancel')));
    await tester.pump();
    expect(batchHidden, 1);
    expect(batchCancelled, 1);
  });

  testWidgets('ChatSessionActions 弹出菜单完整展示置顶归档重命名删除且不被按钮宽度截断', (tester) async {
    final session = ChatSession(
      const CharacterCard(
        id: 'char-1',
        name: '林渡',
        description: '',
        tags: [],
        openingMessage: '你好',
      ),
      id: 's1',
      now: DateTime.utc(2026, 1, 1),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: ChatSessionActions(
              session: session,
              pinned: true,
              onTogglePin: () async => true,
              onToggleArchive: () async => true,
              onRename: (_) async => true,
              onDelete: () async => true,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('session-actions:s1')));
    await tester.pumpAndSettle();

    for (final label in const ['取消置顶', '归档', '重命名', '删除']) {
      final item = find.widgetWithText(PopupMenuItem<String>, label);
      expect(item, findsOneWidget);
      expect(tester.getSize(item).width, greaterThanOrEqualTo(140));
    }
  });

  testWidgets('ChatHistoryTile 展示角色头像并垂直对齐置顶、选中与操作图标', (tester) async {
    final directory = Directory.systemTemp.createTempSync('nyx-tile-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final portrait = File.fromUri(directory.uri.resolve('portrait.png'))
      ..writeAsBytesSync(const <int>[]);
    final session = ChatSession(
      CharacterCard(
        id: 'char-1',
        name: 'Elara',
        description: '',
        tags: const [],
        openingMessage: '你好',
        portraitPath: portrait.path,
      ),
      id: 's-align',
      now: DateTime.utc(2026, 1, 1),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: SizedBox(
            width: 304,
            child: ChatHistoryTile(
              session: session,
              selected: true,
              pinned: true,
              onOpen: () {},
              onRetrySave: () {},
              actions: ChatSessionActions(
                session: session,
                pinned: true,
                onRename: (_) async => true,
              ),
            ),
          ),
        ),
      ),
    );

    final portraitWidget = tester.widget<CharacterPortrait>(
      find.byType(CharacterPortrait),
    );
    expect(portraitWidget.image, isA<FileImage>());

    final pinY = tester.getCenter(find.byIcon(Icons.push_pin_rounded)).dy;
    final selectedY = tester
        .getCenter(find.byIcon(Icons.check_circle_outline))
        .dy;
    final moreY = tester.getCenter(find.byIcon(Icons.more_horiz_rounded)).dy;
    expect((pinY - selectedY).abs(), lessThan(0.5));
    expect((selectedY - moreY).abs(), lessThan(0.5));
  });

  testWidgets('CurrentSessionDrawer 在更多资源中展示聊天文件入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: CurrentSessionDrawer(
            onOpenAppearance: () {},
            onOpenModelSettings: () {},
            onOpenPresets: () {},
            onOpenPlugins: () {},
            onOpenLorebooks: () {},
            onOpenRegex: () {},
            onOpenSearch: () {},
            onOpenSessionNote: () {},
            transferActions: ChatTransferActions(
              asDrawerTile: true,
              onImport: () {},
              onExportJsonl: () {},
            ),
          ),
        ),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('更多资源'),
      200,
      scrollable: find.descendant(
        of: find.byType(CurrentSessionDrawer),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('更多资源'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.descendant(
        of: find.byType(CurrentSessionDrawer),
        matching: find.byType(Scrollable),
      ),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('聊天文件'));
    await tester.pumpAndSettle();
    expect(find.text('导入聊天 JSONL'), findsOneWidget);
    expect(find.text('导出聊天 JSONL'), findsOneWidget);
    // 先关闭聊天文件菜单，不能向被弹层遮住的抽屉发送滚动手势。
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    // 常用资源已前置；回到上方验证可触达，不能要求懒加载列表同时保留屏外项。
    await tester.scrollUntilVisible(
      find.text('作者注释'),
      -200,
      scrollable: find.descendant(
        of: find.byType(CurrentSessionDrawer),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('作者注释').hitTestable(), findsOneWidget);
  });

  testWidgets('ChatSamplingPage 使用分段控制与滑块代替下拉框', (tester) async {
    ChatSamplingOverrides? applied;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatSamplingPage(
          initial: const ChatSamplingOverrides.empty(),
          canApply: true,
          onApply: (value) async {
            applied = value;
            return true;
          },
        ),
      ),
    );

    expect(
      find.byType(DropdownButtonFormField<ChatSamplingMode>),
      findsNothing,
    );
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.text('自定').first);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '应用'));
    await tester.pumpAndSettle();
    expect(applied?.fields[ChatSamplingField.temperature], 1.0);
  });
}
