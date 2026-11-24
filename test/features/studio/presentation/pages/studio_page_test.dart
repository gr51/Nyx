// 验证工作室各模块入口仅转发回调，且备份功能保持不可用。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';
import 'package:nyx/features/studio/presentation/widgets/studio_model_summary.dart';

void main() {
  testWidgets('工坊只通过回调请求导入和九个入口，备份保持不可用', (tester) async {
    final calls = <String>[];
    final callbacks = <String, VoidCallback>{
      '导入': () => calls.add('import'),
      '模型': () => calls.add('model'),
      '世界书': () => calls.add('lorebooks'),
      '预设': () => calls.add('presets'),
      '正则': () => calls.add('regex'),
      '插件': () => calls.add('plugins'),
      '人设': () => calls.add('personas'),
      '记忆': () => calls.add('memory'),
      '资源': () => calls.add('assets'),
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
        onOpenMemory: callbacks['记忆']!,
        onOpenLocalAssets: callbacks['资源']!,
      ),
    );

    expect(find.text('工坊'), findsOneWidget);
    expect(find.text('未配置'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(StudioModelSummary),
        matching: find.textContaining('尚未配置'),
      ),
      findsNothing,
    );
    expect(find.text('模型、路由与供应商'), findsOneWidget);
    expect(find.text('高级资产'), findsOneWidget);
    expect(find.text('7 MODULES'), findsNothing);
    final backupNotice = find.text('暂不可用：当前界面不导出、不保存备份。');
    for (
      var attempt = 0;
      attempt < 4 && backupNotice.evaluate().isEmpty;
      attempt++
    ) {
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await _pumpUi(tester);
    }
    expect(backupNotice, findsOneWidget);
    for (var attempt = 0; attempt < 4; attempt++) {
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await _pumpUi(tester);
    }
    expect(find.text('在线'), findsNothing);

    final actionLabels = <String, String>{
      '+ 导入': 'import',
      '模型配置': 'model',
      '世界书': 'lorebooks',
      '预设': 'presets',
      '正则': 'regex',
      '插件': 'plugins',
      '人设': 'personas',
      '长期记忆': 'memory',
      '本地资源管理器': 'assets',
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
      'memory',
      'assets',
    ]);
  });
}

Future<void> _pumpPage(WidgetTester tester, Widget page) async {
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
    MaterialApp(theme: buildNyxTheme(NyxTheme.paperInk), home: page),
  );
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}
