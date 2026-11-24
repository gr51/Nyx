// 验证世界书空状态、不可操作的字段示意及不同尺寸下的导入入口。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/lorebooks/presentation/pages/lorebooks_page.dart';
import 'package:nyx/features/lorebooks/presentation/widgets/lorebooks_empty_state.dart';
import 'package:nyx/features/lorebooks/presentation/widgets/worldbook_preview.dart';

void main() {
  for (final viewport in const [Size(320, 640), Size(1200, 900)]) {
    testWidgets('世界书空态与字段结构在 ${viewport.width.toInt()} 宽度下不溢出', (tester) async {
      await _pumpPage(tester, viewport: viewport, onImport: () {});

      expect(find.byType(LorebooksPage), findsOneWidget);
      expect(find.byType(LorebooksEmptyState), findsOneWidget);
      expect(find.text('还没有世界书'), findsOneWidget);
      expect(find.textContaining('不会创建任何条目'), findsOneWidget);
      expect(find.byType(WorldbookPreview), findsOneWidget);
      for (final label in const ['启用', '策略', '概率', '关键词']) {
        expect(find.text(label), findsAtLeastNWidgets(1));
      }
      for (final strategy in const ['Constant', 'Keyword', 'Vectorized']) {
        expect(find.text(strategy), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.0, 2.5]) {
    testWidgets('世界书页在 $scale 倍文字下可滚动且结构完整', (tester) async {
      await _pumpPage(
        tester,
        viewport: const Size(320, 640),
        textScale: scale,
        onImport: () {},
      );

      expect(find.text('还没有世界书'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('词条结构（示意）'), 200);
      await _pumpUi(tester);
      expect(find.text('词条结构（示意）'), findsOneWidget);
      final importAction = find.byTooltip('导入');
      await tester.ensureVisible(importAction);
      await _pumpUi(tester);
      expect(importAction.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('导入图标只调用 onImport，示意控件不产生切换或记录', (tester) async {
    var imports = 0;
    await _pumpPage(
      tester,
      viewport: const Size(360, 800),
      onImport: () => imports++,
    );

    final importAction = find.byTooltip('导入');
    expect(
      tester.getSemantics(importAction),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    await tester.tap(importAction);
    await _pumpUi(tester);
    expect(imports, 1);

    final switches = find.byType(Switch);
    expect(switches, findsOneWidget);
    expect(
      tester.getSemantics(switches),
      isSemantics(hasToggledState: true, isEnabled: false, hasTapAction: false),
    );
    expect(find.byType(Checkbox), findsNothing);
    expect(find.text('已导入'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required Size viewport,
  double textScale = 1,
  required VoidCallback onImport,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  await tester.pumpWidget(MaterialApp(home: LorebooksPage(onImport: onImport)));
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}
