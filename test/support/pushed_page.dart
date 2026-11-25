// 提供从下层页面推入被测页面的测试入口，并收集该页面返回的结果。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// The label of the button that pushes the page again.
const pushedPageOpener = '打开';

/// Opens [page] from a page below it, as the app does, so that leaving it can
/// be observed. Returns what each visit popped with, null for none.
Future<List<T?>> openPushedPage<T>(
  WidgetTester tester,
  WidgetBuilder page, {
  double height = 1600,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(360, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final results = <T?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => results.add(
                await Navigator.of(context)
                    .push<T>(MaterialPageRoute(builder: page)),
              ),
              child: const Text(pushedPageOpener),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text(pushedPageOpener));
  await tester.pumpAndSettle();
  return results;
}

/// Presses the button named [label] in the top bar, such as 保存 or 完成.
Future<void> pressBarButton(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(TextButton, label));
  await tester.pumpAndSettle();
}

/// Picks [option] in the dropdown field with [key].
Future<void> chooseOption(WidgetTester tester, Key key, String option) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}
