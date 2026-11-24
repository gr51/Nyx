// 验证人设页如实展示未选择状态且在窄屏下不溢出。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/personas/presentation/pages/personas_page.dart';

void main() {
  testWidgets('persona page shows an unselected local preview', (tester) async {
    await _pumpPage(tester);

    expect(find.text('人设'), findsOneWidget);
    expect(find.text('还没有当前人设'), findsOneWidget);
    expect(find.text('暂无可选项'), findsOneWidget);
    expect(find.text('观测者'), findsNothing);
    expect(find.text('旅人 · K'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('persona preview fits a 320dp viewport', (tester) async {
    await _pumpPage(tester, width: 320);

    final content = find.text('当前没有可显示的本地资源');
    expect(content, findsNothing);
    final card = find.ancestor(
      of: find.text('还没有当前人设'),
      matching: find.byType(Card),
    );
    expect(card, findsOneWidget);
    final rect = tester.getRect(card);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(WidgetTester tester, {double width = 320}) async {
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.view.physicalSize = Size(width * 2, 1600);
  tester.view.devicePixelRatio = 2;
  await tester.pumpWidget(const MaterialApp(home: PersonasPage()));
  await tester.pump();
}
