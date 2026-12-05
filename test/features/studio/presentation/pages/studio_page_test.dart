// 验证工坊模块只转发回调，未装配的共享资源备份入口不显示。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';
import 'package:nyx/features/studio/presentation/widgets/studio_model_summary.dart';
import 'package:nyx/features/studio/presentation/widgets/studio_module_navigation.dart';
import 'package:nyx/features/studio/presentation/widgets/studio_module_tile.dart';

void main() {
  testWidgets('窄屏大字号下长模型和资源名称不挤占入口标题', (tester) async {
    const label = '很长的模型或资源名称 very-long-model-name';
    await _pumpPage(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              StudioModelSummary(
                configured: true,
                modelLabel: label,
                onOpenModelSettings: () {},
              ),
              StudioModuleNavigation(
                modules: [
                  StudioModuleTile(
                    title: '默认外观',
                    value: label,
                    icon: Icons.palette_outlined,
                    onTap: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      textScale: 2,
    );
    for (final title in ['模型配置', '默认外观']) {
      final text = tester.renderObject<RenderBox>(find.text(title));
      expect(text.size.width, greaterThanOrEqualTo(136));
    }
  });

  testWidgets('320dp 与两倍字体下所有入口可滚动触达且没有状态占位', (tester) async {
    final calls = <String>[];
    VoidCallback callback(String name) =>
        () => calls.add(name);
    await _pumpPage(
      tester,
      StudioPage(
        onImport: callback('+ 导入'),
        onOpenModelSettings: callback('模型配置'),
        onOpenLorebooks: callback('世界书'),
        onOpenPresets: callback('预设'),
        onOpenRegex: callback('正则'),
        onOpenPlugins: callback('插件'),
        onOpenPersonas: callback('人设'),
        onOpenQuickPhrases: callback('快捷短语'),
        onOpenAppearance: callback('默认外观'),
        onOpenMemory: callback('长期记忆'),
        onOpenResourceBackup: callback('资源备份'),
      ),
      textScale: 2,
    );
    expect(find.text('尚未配置'), findsNothing);
    expect(find.text('酒馆兼容'), findsNothing);
    expect(find.text('兼容包与酒馆扩展'), findsNothing);
    expect(find.text('兼容矩阵与许可'), findsNothing);
    expect(find.text('本地资源管理器'), findsNothing);
    for (final label in [
      '+ 导入',
      '模型配置',
      '默认外观',
      '人设',
      '世界书',
      '预设',
      '正则',
      '快捷短语',
      '长期记忆',
      '插件',
      '资源备份',
    ]) {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await _pumpUi(tester);
      await tester.tap(target);
      await _pumpUi(tester);
      expect(calls.last, label);
    }
  });

  testWidgets('工坊仅展示已接入的入口，不开放长期记忆占位', (tester) async {
    final calls = <String>[];
    final callbacks = <String, VoidCallback>{
      '导入': () => calls.add('import'),
      '模型': () => calls.add('model'),
      '世界书': () => calls.add('lorebooks'),
      '预设': () => calls.add('presets'),
      '正则': () => calls.add('regex'),
      '插件': () => calls.add('plugins'),
      '人设': () => calls.add('personas'),
    };

    await _pumpPage(
      tester,
      StudioPage(
        onImport: callbacks['导入']!,
        onOpenModelSettings: callbacks['模型']!,
        onOpenLorebooks: callbacks['世界书']!,
        onOpenPresets: callbacks['预设']!,
        onOpenRegex: callbacks['正则']!,
        onOpenPlugins: callbacks['插件']!,
        onOpenPersonas: callbacks['人设']!,
      ),
    );

    expect(find.text('工坊'), findsOneWidget);
    expect(find.text('长期记忆'), findsNothing);
    expect(find.text('兼容矩阵与许可'), findsNothing);
    expect(find.text('本地资源管理器'), findsNothing);
    expect(find.text('未配置'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(StudioModelSummary),
        matching: find.textContaining('尚未配置'),
      ),
      findsNothing,
    );
    // 行内不再显示说明副标题，当前值改在行尾展示。
    expect(find.text('模型、路由与供应商'), findsNothing);
    expect(find.text('外观与人设'), findsOneWidget);
    expect(find.text('创作资产'), findsOneWidget);
    expect(find.text('扩展'), findsOneWidget);
    expect(find.text('7 MODULES'), findsNothing);
    expect(find.text('资源备份'), findsNothing);
    expect(find.text('暂不可用：当前界面不导出、不保存备份。'), findsNothing);
    expect(find.text('在线'), findsNothing);

    final actionLabels = <String, String>{
      '+ 导入': 'import',
      '模型配置': 'model',
      '世界书': 'lorebooks',
      '预设': 'presets',
      '正则': 'regex',
      '插件': 'plugins',
      '人设': 'personas',
    };
    for (final entry in actionLabels.entries) {
      final element = find.text(entry.key).evaluate().single;
      VoidCallback? action;
      element.visitAncestorElements((ancestor) {
        final widget = ancestor.widget;
        if (widget is TextButton) {
          action = widget.onPressed;
          return false;
        }
        if (widget is InkWell && action == null) {
          action = widget.onTap;
          return false;
        }
        return true;
      });
      expect(action, isNotNull, reason: entry.key);
      action!();
      expect(calls.last, entry.value);
    }

    expect(calls, [
      'import',
      'model',
      'lorebooks',
      'presets',
      'regex',
      'plugins',
      'personas',
    ]);
  });

  testWidgets('320dp 两倍字体下模型入口能显示未配置、当前模型和待读取状态', (tester) async {
    Future<void> pump(bool? configured, String? label) => _pumpPage(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: StudioModelSummary(
            onOpenModelSettings: () {},
            configured: configured,
            modelLabel: label,
          ),
        ),
      ),
      textScale: 2,
    );

    await pump(false, null);
    expect(find.text('未配置模型连接'), findsOneWidget);
    expect(find.text('去配置'), findsOneWidget);

    await pump(true, 'gpt-4o');
    expect(find.text('gpt-4o'), findsOneWidget);
    expect(find.text('未配置模型连接'), findsNothing);
    expect(find.text('去配置'), findsNothing);
    expect(find.text('管理'), findsOneWidget);

    await pump(null, null);
    expect(find.text('去配置'), findsNothing);
    expect(find.text('点击管理模型与路由'), findsOneWidget);
  });
}

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  double textScale = 1,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: page,
    ),
  );
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
