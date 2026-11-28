// 验证本地资源页的真实空状态、导入回调与窄屏布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/local_assets/presentation/pages/local_assets_page.dart';

void main() {
  testWidgets('assets page routes import requests to the app callback', (
    tester,
  ) async {
    var imports = 0;
    await _pumpPage(tester, () => imports++);

    expect(find.text('本地背景图库'), findsOneWidget);
    expect(find.text('资源列表'), findsOneWidget);
    expect(find.text('列表为空'), findsOneWidget);
    expect(find.text('indigo_night_mist.webp'), findsNothing);
    expect(find.text('8,192 tok'), findsNothing);
    expect(find.text('已应用背景'), findsNothing);
    expect(find.byTooltip('导入资源'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);

    await tester.tap(find.byTooltip('导入资源'));
    await tester.pump();
    expect(imports, 1);

    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(imports, 2);
  });

  testWidgets('assets empty state fits a 320dp viewport', (tester) async {
    await _pumpPage(tester, () {});

    final button = find.byType(FilledButton);
    expect(tester.getRect(button).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(button).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(WidgetTester tester, VoidCallback onImport) async {
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.view.physicalSize = const Size(640, 1600);
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(home: LocalAssetsPage(onImport: onImport)),
  );
  await tester.pump();
}
