// 验证路由成员菜单的单指与键盘替代、边界禁用和窄屏大字布局。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/presentation/widgets/model_routing_member_tile.dart';

void main() {
  Future<void> pump(WidgetTester tester, VoidCallback down) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            children: [
              ModelRoutingMemberTile(
                modelId: 'long-model-name/precise-upstream-id',
                providerName: '合成供应商',
                index: 0,
                manual: false,
                selected: false,
                saving: false,
                onPick: null,
                onMoveUp: null,
                onMoveDown: down,
                onRemove: () {},
                tileKey: const Key('member'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('成员菜单保留单指下移，并禁用首项上移', (tester) async {
    var moves = 0;
    await pump(tester, () => moves++);
    expect(find.byTooltip('拖动排序'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
    await tester.tap(find.byTooltip('成员操作'));
    await tester.pumpAndSettle();
    final up = tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.text('上移'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    expect(up.enabled, isFalse);
    await tester.tap(find.text('下移'));
    await tester.pumpAndSettle();
    expect(moves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('键盘可打开成员菜单并完成下移', (tester) async {
    var moves = 0;
    await pump(tester, () => moves++);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('下移'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(moves, 1);
    expect(tester.takeException(), isNull);
  });
}
