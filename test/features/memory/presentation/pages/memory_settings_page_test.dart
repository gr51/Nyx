// 验证长期记忆与上下文预算仅在页面内预览，并适配窄屏布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';

void main() {
  testWidgets('memory page shows a local-only LTM and context preview', (
    tester,
  ) async {
    await _pumpPage(tester);

    expect(find.text('长期记忆'), findsOneWidget);
    expect(find.text('启用长期记忆 (LTM)'), findsOneWidget);
    expect(find.text('短期上下文窗口'), findsOneWidget);
    expect(find.text('8,192 tok'), findsOneWidget);
    expect(find.textContaining('不启动记忆管道'), findsOneWidget);
    expect(find.textContaining('不保存'), findsOneWidget);
    expect(find.textContaining('记忆浏览'), findsNothing);
  });

  testWidgets('preview controls change only this page', (tester) async {
    await _pumpPage(tester);

    var switches = find.byType(Switch);
    expect(switches, findsOneWidget);
    expect(tester.widget<Switch>(switches).value, isFalse);
    await tester.tap(switches);
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    final slider = find.byType(Slider);
    expect(slider, findsOneWidget);
    await tester.tapAt(tester.getCenter(slider) + const Offset(40, 0));
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, greaterThan(8192));
    expect(find.textContaining(' tok'), findsWidgets);
  });

  testWidgets('memory preview fits a 320dp viewport', (tester) async {
    await _pumpPage(tester);

    final switcher = find.byType(Switch);
    final slider = find.byType(Slider);
    expect(tester.getRect(switcher).right, lessThanOrEqualTo(320));
    expect(tester.getRect(slider).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(WidgetTester tester) async {
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.view.physicalSize = const Size(640, 1600);
  tester.view.devicePixelRatio = 2;
  await tester.pumpWidget(const MaterialApp(home: MemorySettingsPage()));
  await tester.pump();
}
