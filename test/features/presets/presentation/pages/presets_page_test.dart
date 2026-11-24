// 验证预设空状态、静态提示词栈及大字号和窄屏下的导入入口。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/presets/presentation/pages/presets_page.dart';
import 'package:nyx/features/presets/presentation/widgets/preset_selector_preview.dart';
import 'package:nyx/features/presets/presentation/widgets/presets_empty_state.dart';
import 'package:nyx/features/presets/presentation/widgets/prompt_stack_preview.dart';

void main() {
  for (final viewport in const [Size(320, 640), Size(1200, 900)]) {
    testWidgets('预设空态、选择器与提示词栈在 ${viewport.width.toInt()} 宽度下不溢出', (
      tester,
    ) async {
      await _pumpPage(tester, viewport: viewport, onImport: () {});

      expect(find.byType(PresetsPage), findsOneWidget);
      expect(find.byType(PresetsEmptyState), findsOneWidget);
      expect(find.text('还没有预设'), findsOneWidget);
      expect(find.textContaining('不会应用任何预设'), findsOneWidget);
      expect(find.byType(PresetSelectorPreview), findsOneWidget);
      expect(find.text('暂无可选用预设'), findsOneWidget);
      expect(find.byType(PromptStackPreview), findsOneWidget);
      await tester.scrollUntilVisible(find.text('1. Main System Prompt'), 200);
      await _pumpUi(tester);
      for (final label in const ['1. Main System Prompt', 'SYSTEM', 'USER']) {
        expect(find.text(label), findsAtLeastNWidgets(1));
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.0, 2.5]) {
    testWidgets('预设页在 $scale 倍文字下可滚动且结构完整', (tester) async {
      await _pumpPage(
        tester,
        viewport: const Size(320, 640),
        textScale: scale,
        onImport: () {},
      );

      expect(find.text('还没有预设'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('提示词栈（示意）'), 200);
      await _pumpUi(tester);
      expect(find.text('提示词栈（示意）'), findsOneWidget);
      final importAction = find.byTooltip('导入');
      await tester.ensureVisible(importAction);
      await _pumpUi(tester);
      expect(importAction.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('导入图标只调用 onImport，示意控件不能选用或执行提示词', (tester) async {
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
    expect(switches, findsNWidgets(3));
    for (final index in [0, 1, 2]) {
      expect(
        tester.getSemantics(switches.at(index)),
        isSemantics(
          hasToggledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
    }
    final selectButton = find.widgetWithText(OutlinedButton, '选用');
    expect(selectButton, findsOneWidget);
    expect(
      tester.getSemantics(selectButton),
      isSemantics(isButton: true, isEnabled: false),
    );
    expect(find.text('已选用'), findsNothing);
    expect(find.text('已应用'), findsNothing);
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
  await tester.pumpWidget(MaterialApp(home: PresetsPage(onImport: onImport)));
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}
