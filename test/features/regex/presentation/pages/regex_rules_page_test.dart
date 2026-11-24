// 验证正则页仅展示规则与时机结构，并通过回调请求导入。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/regex/presentation/pages/regex_rules_page.dart';

void main() {
  testWidgets('正则页展示规则与时机结构，只转发导入回调', (tester) async {
    var importRequests = 0;

    await _pumpPage(tester, RegexRulesPage(onImport: () => importRequests++));

    expect(find.byType(NyxPageScaffold), findsOneWidget);
    expect(find.text('正则'), findsOneWidget);
    expect(find.text('+ 导入'), findsOneWidget);
    expect(find.text('规则结构'), findsOneWidget);
    expect(find.textContaining('匹配表达式'), findsOneWidget);
    expect(find.textContaining('时机：接收时 / 仅显示 / 显示与发送'), findsOneWidget);
    expect(find.textContaining('暂无规则'), findsOneWidget);
    expect(find.textContaining('<status>'), findsOneWidget);

    final importAction = find.widgetWithText(TextButton, '+ 导入');
    await tester.ensureVisible(importAction);
    await _pumpUi(tester);
    expect(
      tester.getSemantics(importAction),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    expect(importRequests, 0);

    await tester.tap(importAction);
    await _pumpUi(tester);
    expect(importRequests, 1);

    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('启用'), findsNothing);
    expect(find.text('卸载'), findsNothing);
  });
}

Future<void> _pumpPage(WidgetTester tester, Widget page) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 800);

  await tester.pumpWidget(MaterialApp(home: page));
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
