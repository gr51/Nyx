// 验证智能导入说明弹层的真实未选择状态、关闭操作与自适应滚动。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_sheet.dart';

void main() {
  for (final viewport in const [Size(320, 640), Size(360, 800)]) {
    group(
      'SmartImportSheet ${viewport.width.toInt()}x${viewport.height.toInt()}',
      () {
        testWidgets(
          'characterOnly states truthful no-selection and dismisses',
          (tester) async {
            var closed = 0;
            await _pumpSheet(
              tester,
              size: viewport,
              child: SmartImportSheet(
                characterOnly: true,
                onClose: () => closed++,
              ),
            );

            expect(find.text('角色卡导入说明'), findsOneWidget);
            expect(find.byTooltip('关闭导入预览'), findsOneWidget);
            expect(find.text('知道了'), findsOneWidget);
            expect(find.text('支持格式：PNG 角色卡、JSON、CHARX'), findsOneWidget);
            expect(find.text('尚未选择文件'), findsOneWidget);
            expect(find.text('文件选择、解析与保存尚未接入，本次预览不会创建角色。'), findsOneWidget);
            expect(find.text('确认导入'), findsNothing);
            expect(find.textContaining('sample'), findsNothing);

            await _tap(tester, find.text('知道了'));
            expect(closed, 1);
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets('general mode lists formats and scrolls at 2x text', (
          tester,
        ) async {
          var closed = 0;
          await _pumpSheet(
            tester,
            size: viewport,
            textScale: 2,
            child: SmartImportSheet(onClose: () => closed++),
          );

          expect(find.text('全格式智能嗅探导入'), findsOneWidget);
          expect(find.text('支持格式：PNG、JSON、.tpg、.zip'), findsOneWidget);
          expect(find.text('尚未选择文件'), findsOneWidget);
          final dismiss = find.text('知道了');
          await tester.ensureVisible(dismiss);
          await _pump(tester);
          expect(dismiss.hitTestable(), findsOneWidget);
          await _tap(tester, find.byTooltip('关闭导入预览'));
          expect(closed, 1);
          expect(tester.takeException(), isNull);
        });
      },
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await _pump(tester);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pump(tester);
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  required Size size,
  required Widget child,
  double textScale = 1,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  await tester.pumpWidget(
    MaterialApp(
      home: Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Center(child: SizedBox.expand(child: child)),
          ),
        ),
      ),
    ),
  );
  await _pump(tester);
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}
