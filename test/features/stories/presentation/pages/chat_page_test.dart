// 验证兼容展示模式的聊天页面、抽屉导航和大字号可用性。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/library/presentation/widgets/library_character_tile.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_action_sheet.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_dialogue_message.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_history_drawer.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';
import 'package:nyx/features/stories/presentation/widgets/in_chat_search_bar.dart';
import 'package:nyx/features/stories/presentation/widgets/message_context_sheet.dart';

import '../../../../support/character_card_fixture.dart';

const _history = 'open history';
const _session = 'open session';
const _characters = 'open characters';
const _studio = 'open studio';
const _appearance = 'open appearance';
const _model = 'open model';
const _presets = 'open presets';
const _plugins = 'open plugins';
const _lorebooks = 'open lorebooks';
const _regex = 'open regex';
const _actions = 'open actions';
const _import = 'open import';
const _search = 'search query';

void main() {
  testWidgets(
    'selecting an imported card shows its image and formatted opening',
    (tester) async {
      final draft = decodeCharacterFile(cardPng());
      final directory = Directory.systemTemp.createTempSync('nyx-chat-test-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final portrait = File.fromUri(directory.uri.resolve('portrait.png'))
        ..writeAsBytesSync(draft.portraitBytes!);
      await _pumpPage(
        tester,
        onOpenCharacters: () async =>
            draft.card.withPortraitPath(portrait.path),
      );

      expect(find.byType(CharacterPortrait), findsNothing);
      await tester.tap(find.text('浏览角色'));
      await tester.pumpAndSettle();
      expect(find.text('你好，我是测试角色。'), findsOneWidget);
      expect(find.byTooltip('查看测试角色的原图'), findsOneWidget);
      expect(
        tester
            .widgetList<CharacterPortrait>(find.byType(CharacterPortrait))
            .map((widget) => widget.image),
        everyElement(isA<FileImage>()),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('selecting the built-in character adds its opening only once', (
    tester,
  ) async {
    await _pumpPage(tester, withLibraryRoute: true);
    expect(find.text('未选择角色'), findsOneWidget);
    expect(find.text(builtInCharacters.single.openingMessage), findsNothing);

    for (var i = 0; i < 2; i++) {
      await _tapIcon(tester, '打开对话抽屉');
      await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPage), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(LibraryCharacterTile),
          matching: find.text('林渡'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '开始新对话'));
      await tester.pumpAndSettle();
    }

    expect(
      find.text('林渡'),
      findsNWidgets(2),
      reason: 'header and speaker label',
    );
    expect(find.textContaining('林渡把一张船票摊在柜台上。票角被水洇开'), findsOneWidget);
    expect(find.byType(ChatDialogueMessage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cancelling character selection leaves the empty chat unchanged',
    (tester) async {
      await _pumpPage(tester, withLibraryRoute: true);
      await _tapIcon(tester, '打开对话抽屉');
      await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPage), findsNothing);
      expect(find.text('未选择角色'), findsOneWidget);
      expect(find.text('还没有对话'), findsOneWidget);
      expect(find.byType(ChatDialogueMessage), findsNothing);
    },
  );

  for (final viewport in <Size>[const Size(320, 640), const Size(360, 800)]) {
    testWidgets('empty chat stays usable at ${viewport.width.toInt()}dp', (
      tester,
    ) async {
      await _pumpPage(tester, size: viewport);

      expect(find.text('对话'), findsOneWidget);
      expect(find.text('还没有对话'), findsOneWidget);
      expect(find.byTooltip('发送（暂不可用）'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('发送（暂不可用）'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('header opens both drawers and forwards callbacks', (
    tester,
  ) async {
    final calls = <String>[];
    await _pumpPage(tester, calls: calls);

    await tester.tap(find.byTooltip('打开对话抽屉'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatHistoryDrawer), findsOneWidget);
    expect(calls, contains(_history));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChatHistoryDrawer), findsNothing);

    await _tapIcon(tester, '打开当前会话侧栏');
    expect(find.byType(CurrentSessionDrawer), findsOneWidget);
    expect(calls, contains(_session));
  });

  testWidgets('返回只收起左右抽屉，关闭动画中也不退出 Android', (tester) async {
    final platformCalls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _pumpPage(tester);
    for (final (label, drawer) in [
      ('打开对话抽屉', find.byType(ChatHistoryDrawer)),
      ('打开当前会话侧栏', find.byType(CurrentSessionDrawer)),
    ]) {
      await _tapIcon(tester, label);
      expect(drawer, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      expect(find.byType(ChatPage), findsOneWidget);
    }
    expect(platformCalls, isNot(contains('SystemNavigator.pop')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('关抽屉期间重复点击工坊只触发一次', (tester) async {
    final calls = <String>[];
    await _pumpPage(tester, calls: calls);
    await _tapIcon(tester, '打开对话抽屉');
    final button = find.widgetWithText(OutlinedButton, '工坊');
    await tester.tap(button);
    await tester.tap(button);
    expect(calls.where((call) => call == _studio), isEmpty);
    await tester.pumpAndSettle();
    expect(calls.where((call) => call == _studio), [_studio]);
    expect(find.byType(ChatHistoryDrawer), findsNothing);
  });

  testWidgets('history drawer exposes only character and studio actions', (
    tester,
  ) async {
    final calls = <String>[];
    await _pumpPage(tester, calls: calls);
    await _tapIcon(tester, '打开对话抽屉');

    expect(find.byTooltip('智能导入'), findsNothing);
    expect(find.text('智能导入'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, '角色'));
    await tester.pumpAndSettle();
    expect(calls, contains(_characters));
    expect(find.byType(ChatHistoryDrawer), findsNothing);

    await _tapIcon(tester, '打开对话抽屉');
    await tester.tap(find.widgetWithText(OutlinedButton, '工坊'));
    await tester.pumpAndSettle();
    expect(calls, contains(_studio));
    expect(find.byType(ChatHistoryDrawer), findsNothing);
  });

  testWidgets('session drawer forwards all destination callbacks', (
    tester,
  ) async {
    final calls = <String>[];
    await _pumpPage(
      tester,
      calls: calls,
      initialCharacter: builtInCharacters.single,
    );

    for (final entry in <String, String>{
      '外观': _appearance,
      '模型': _model,
      '预设': _presets,
      '插件': _plugins,
      '世界书': _lorebooks,
      '正则': _regex,
    }.entries) {
      await _tapIcon(tester, '打开当前会话侧栏');
      final drawerScrollable = find.descendant(
        of: find.byType(CurrentSessionDrawer),
        matching: find.byType(Scrollable),
      );
      if (entry.key == '插件' || entry.key == '正则') {
        final more = find.byKey(const Key('current-session-more-resources'));
        await tester.scrollUntilVisible(
          more,
          170,
          scrollable: drawerScrollable,
        );
        await tester.tap(more);
        await tester.pumpAndSettle();
      }
      final target = entry.key == '外观'
          ? find.widgetWithText(FilledButton, entry.key)
          : find.widgetWithText(ListTile, entry.key);
      await tester.scrollUntilVisible(
        target,
        170,
        scrollable: drawerScrollable,
      );
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(calls.last, entry.value);
      expect(find.byType(CurrentSessionDrawer), findsNothing);
    }

    await _tapIcon(tester, '打开当前会话侧栏');
    await tester.tap(find.widgetWithText(OutlinedButton, '会话内搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(InChatSearchBar), findsOneWidget);
  });

  testWidgets('composer actions show an inert menu', (tester) async {
    final calls = <String>[];
    await _pumpPage(tester, calls: calls);

    await _tapIcon(tester, '快捷动作');
    expect(calls, contains(_actions));
    expect(find.byType(ChatActionSheet), findsOneWidget);
    for (final action in <String>['插入动作', '插入对话', '继续生成', '帮我回复']) {
      expect(
        tester
            .widget<InkWell>(
              find.ancestor(
                of: find.text(action),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
      );
    }
  });

  testWidgets('in-chat search reports queries and closes', (tester) async {
    final calls = <String>[];
    await _pumpPage(
      tester,
      calls: calls,
      initialCharacter: builtInCharacters.single,
    );
    await _tapIcon(tester, '打开当前会话侧栏');
    await tester.tap(find.widgetWithText(OutlinedButton, '会话内搜索'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '星野');
    expect(calls, contains(_search));
    expect(find.byTooltip('关闭搜索'), findsOneWidget);
    await _tapIcon(tester, '关闭搜索');
    expect(find.byType(InChatSearchBar), findsNothing);
  });

  testWidgets('message context actions stay disabled without handlers', (
    tester,
  ) async {
    final calls = <String>[];
    await _pumpPage(
      tester,
      calls: calls,
      messages: const [ChatDialogueMessage(body: '第一条消息', isUser: true)],
    );

    await tester.longPress(find.text('第一条消息'));
    await tester.pumpAndSettle();

    expect(find.text('第一条消息'), findsNWidgets(2));
    expect(find.byType(MessageContextSheet), findsOneWidget);
    for (final action in <String>['复制', '编辑', '隐藏', '删除']) {
      final button = tester.widget<InkWell>(
        find.ancestor(of: find.text(action), matching: find.byType(InkWell)),
      );
      expect(button.onTap, isNull, reason: '$action must not fake success');
    }
    expect(find.text('折叠'), findsNothing);
    expect(calls, isNot(contains('copy')));
  });

  testWidgets('2x text keeps empty chat and drawers operable', (tester) async {
    await _pumpPage(tester, size: const Size(320, 640), textScale: 2);

    final chat = tester.element(find.byType(ChatPage));
    expect(MediaQuery.textScalerOf(chat).scale(16), 32);
    expect(find.text('还没有对话'), findsOneWidget);

    await _tapIcon(tester, '打开对话抽屉');
    expect(find.byType(ChatHistoryDrawer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(
  WidgetTester tester, {
  List<String>? calls,
  Future<CharacterCard?> Function()? onOpenCharacters,
  bool withLibraryRoute = false,
  Size size = const Size(360, 800),
  double textScale = 1,
  List<Widget> messages = const [],
  CharacterCard? initialCharacter,
}) async {
  final recordedCalls = calls ?? <String>[];
  final navigatorKey = GlobalKey<NavigatorState>();
  final openCharacters =
      onOpenCharacters ??
      (withLibraryRoute
          ? () => navigatorKey.currentState!.pushNamed<CharacterCard>(
              '/characters',
            )
          : () async {
              recordedCalls.add(_characters);
              return null;
            });
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData.fromView(tester.view)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: MaterialApp(
        navigatorKey: navigatorKey,
        routes: withLibraryRoute
            ? {
                '/characters': (context) => LibraryPage(
                  onImport: () async => null,
                  onSelect: (character) =>
                      navigatorKey.currentState?.pop<CharacterCard>(character),
                  onOpenSettings: () {},
                ),
              }
            : const <String, WidgetBuilder>{},
        home: Theme(
          data: buildNyxTheme(NyxTheme.darkStar),
          child: ChatPage(
            initialCharacter: initialCharacter,
            messages: messages,
            onOpenHistory: () => recordedCalls.add(_history),
            onOpenSessionContext: () => recordedCalls.add(_session),
            onOpenCharacters: openCharacters,
            onOpenStudio: () => recordedCalls.add(_studio),
            onOpenAppearance: () => recordedCalls.add(_appearance),
            onOpenModelSettings: () => recordedCalls.add(_model),
            onOpenPresets: () => recordedCalls.add(_presets),
            onOpenPlugins: () => recordedCalls.add(_plugins),
            onOpenLorebooks: () => recordedCalls.add(_lorebooks),
            onOpenRegex: () => recordedCalls.add(_regex),
            onOpenComposerActions: () => recordedCalls.add(_actions),
            onOpenImport: () => recordedCalls.add(_import),
            onSearchQueryChanged: (_) => recordedCalls.add(_search),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapIcon(WidgetTester tester, String tooltip) async {
  final target = find.byTooltip(tooltip);
  expect(target, findsOneWidget, reason: tooltip);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
