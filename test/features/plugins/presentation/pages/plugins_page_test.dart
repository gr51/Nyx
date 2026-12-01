// 验证插件工坊实际包管理的预览、权限确认、取消、搜索与卸载，不触发运行时。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';

import '../../../../support/memory_plugin_package_repository.dart';

void main() {
  testWidgets('安装只打开清单预览；取消不发布', (tester) async {
    final repository = MemoryPluginPackageRepository();
    await _pump(
      tester,
      PluginsPage(repository: repository, picker: () async => Uint8List(1)),
    );
    await _scrollTo(tester, find.text('暂无插件'));
    expect(find.text('暂无插件'), findsOneWidget);
    expect(find.text('管理结构（未接入）'), findsNothing);
    await tester.tap(find.text('安装 .tpg'));
    await _settle(tester);
    expect(repository.previews, 1);
    expect(repository.confirms, 0);
    expect(find.text('声明权限'), findsOneWidget);
    expect(find.textContaining('storage.local'), findsOneWidget);
    expect(find.text('只安装文件，不会运行插件。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _settle(tester);
    expect(repository.confirms, 0);
    await _scrollTo(tester, find.text('暂无插件'));
    expect(find.text('暂无插件'), findsOneWidget);
  });

  testWidgets('显式同意权限后安装显示真实列表，并通过确认卸载', (tester) async {
    final repository = MemoryPluginPackageRepository();
    await _pump(
      tester,
      PluginsPage(repository: repository, picker: () async => Uint8List(1)),
    );
    await tester.tap(find.text('安装 .tpg'));
    await _settle(tester);
    await tester.tap(find.text('同意权限并安装'));
    await _settle(tester);
    expect(repository.confirms, 1);
    expect(repository.lastGrants, {PluginCapability.storageLocal});
    expect(repository.lastExpectedDigest, isNull);
    await _scrollTo(tester, find.text('本地插件'));
    expect(find.text('本地插件'), findsOneWidget);
    expect(find.text('仅安装 · 未运行'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.text('卸载'));
    await _settle(tester);
    expect(repository.removals, 0);
    await tester.tap(find.text('确认卸载'));
    await _settle(tester);
    expect(repository.removals, 1);
    await _scrollTo(tester, find.text('暂无插件'));
    expect(find.text('暂无插件'), findsOneWidget);
  });

  testWidgets('搜索匹配名称或 ID，清空恢复真实列表', (tester) async {
    final repository = MemoryPluginPackageRepository()
      ..installed.add(samplePluginInstallation());
    await _pump(
      tester,
      PluginsPage(repository: repository, picker: () async => null),
    );
    await tester.enterText(find.byType(TextField), 'sample');
    await _settle(tester);
    expect(find.text('本地插件'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await _settle(tester);
    expect(find.text('未找到匹配插件'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await _settle(tester);
    await _scrollTo(tester, find.text('本地插件'));
    expect(find.text('本地插件'), findsOneWidget);
  });

  testWidgets('无效包显示可恢复错误而不会安装', (tester) async {
    final repository = MemoryPluginPackageRepository()..failPreview = true;
    await _pump(
      tester,
      PluginsPage(repository: repository, picker: () async => Uint8List(1)),
    );
    await tester.tap(find.text('安装 .tpg'));
    await _settle(tester);
    expect(find.text('插件入口文件不存在'), findsOneWidget);
    expect(repository.confirms, 0);
    expect(find.text('声明权限'), findsNothing);
    repository.failPreview = false;
    await tester.tap(find.text('重试'));
    await _settle(tester);
    expect(find.text('声明权限'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _settle(tester);
  });

  testWidgets('320 宽与双倍文字清单可滚动且不溢出', (tester) async {
    final repository = MemoryPluginPackageRepository();
    await _pump(
      tester,
      PluginsPage(repository: repository, picker: () async => Uint8List(1)),
      width: 320,
      scale: 2,
    );
    final install = find.text('安装 .tpg');
    await tester.ensureVisible(install);
    await tester.tap(install);
    await _settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('取消'));
    await tester.tap(find.text('取消'));
    await _settle(tester);
  });
}

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  double width = 360,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: page,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull);
}

/// 工坊先展示内置插件目录，已安装列表位于其下方，需要滚动到目标。
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}
