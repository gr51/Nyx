// 验证右侧所有入口服务当前会话，模型与人设入口忙碌时不可改选。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';

void main() {
  testWidgets('会话模型关闭侧栏后选择，不显示全局管理入口', (tester) async {
    final calls = <String>[];
    void noop() {}
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: CurrentSessionDrawer(
            onOpenAppearance: noop,
            onOpenModelSettings: () => calls.add('model'),
            onOpenPresets: noop,
            onOpenPlugins: noop,
            onOpenLorebooks: noop,
            onOpenRegex: noop,
            onOpenSearch: noop,
            onClose: () => calls.add('close'),
          ),
        ),
      ),
    );
    expect(find.text('当前会话'), findsOneWidget);
    expect(find.text('全局配置'), findsNothing);
    expect(find.text('全局管理'), findsNothing);
    // 侧栏只显示当前值；沿用全局状态不另设标签。
    expect(
      find.descendant(
        of: find.byKey(const Key('current-session-model')),
        matching: find.text('未选择模型'),
      ),
      findsOneWidget,
    );
    expect(find.text('仅此会话'), findsNothing);
    await tester.tap(find.byKey(const Key('current-session-model')));
    await tester.pumpAndSettle();
    expect(calls, ['close', 'model']);
  });

  testWidgets('人设入口关闭侧栏后选择，生成中不可改选，未提供时不显示', (tester) async {
    final calls = <String>[];
    void noop() {}
    Widget drawer({VoidCallback? onOpenPersona, bool canChange = true}) =>
        MaterialApp(
          theme: buildNyxTheme(NyxTheme.paperInk),
          home: Scaffold(
            body: CurrentSessionDrawer(
              canChangeModel: canChange,
              onOpenPersona: onOpenPersona,
              personaLabel: '旅人',
              followsDefaultPersona: false,
              onOpenAppearance: noop,
              onOpenModelSettings: noop,
              onOpenPresets: noop,
              onOpenPlugins: noop,
              onOpenLorebooks: noop,
              onOpenRegex: noop,
              onOpenSearch: noop,
              onClose: () => calls.add('close'),
            ),
          ),
        );
    const tile = Key('current-session-persona');

    await tester.pumpWidget(drawer());
    expect(find.byKey(tile), findsNothing);

    await tester.pumpWidget(drawer(onOpenPersona: () => calls.add('persona')));
    await tester.scrollUntilVisible(
      find.byKey(tile),
      120,
      scrollable: find.byType(Scrollable),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byKey(tile), matching: find.text('旅人')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(tile), matching: find.text('仅此会话')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(tile));
    await tester.pumpAndSettle();
    expect(calls, ['close', 'persona']);

    await tester.pumpWidget(drawer(onOpenPersona: noop, canChange: false));
    await tester.scrollUntilVisible(
      find.byKey(tile),
      120,
      scrollable: find.byType(Scrollable),
    );
    expect(tester.widget<ListTile>(find.byKey(tile)).onTap, isNull);
  });

  testWidgets('没有会话或生成中时禁用模型选择', (tester) async {
    void noop() {}
    for (final hasSession in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNyxTheme(NyxTheme.paperInk),
          home: Scaffold(
            body: CurrentSessionDrawer(
              hasSession: hasSession,
              canChangeModel: false,
              onOpenAppearance: noop,
              onOpenModelSettings: noop,
              onOpenPresets: noop,
              onOpenPlugins: noop,
              onOpenLorebooks: noop,
              onOpenRegex: noop,
              onOpenSearch: noop,
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<ListTile>(find.byKey(const Key('current-session-model')))
            .onTap,
        isNull,
      );
    }
  });
}
