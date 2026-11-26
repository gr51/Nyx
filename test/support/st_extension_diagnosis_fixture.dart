// 提供纯合成扩展摘要、可控异步仓库和诊断界面的主题测试宿主，不访问文件或网络。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';
import 'package:nyx/features/plugins/domain/repositories/st_extension_diagnosis_repository.dart';

StExtensionDiagnosis syntheticExtensionDiagnosis({
  String name = '合成扩展甲',
  Iterable<String> requiredModules = const ['synthetic-required'],
  Iterable<String> optionalModules = const ['synthetic-optional'],
  Iterable<String> extensionDependencies = const ['synthetic-dependency'],
  String minimumClientVersion = 'synthetic-version-1',
  StExtensionKind kind = StExtensionKind.page,
  Iterable<StExtensionCapability> capabilities = const {
    StExtensionCapability.dom,
    StExtensionCapability.network,
    StExtensionCapability.stContext,
  },
  Iterable<StExtensionBlocker> blockers = const {
    StExtensionBlocker.unsupportedStHost,
    StExtensionBlocker.networkUnavailable,
  },
}) => StExtensionDiagnosis(
  manifest: StExtensionManifestSummary(
    displayName: name,
    requiredModules: requiredModules,
    optionalModules: optionalModules,
    extensionDependencies: extensionDependencies,
    minimumClientVersion: minimumClientVersion,
    hasScript: true,
    hasStyle: true,
    hasHooks: false,
    hasGenerationInterceptor: false,
    unknownFieldCount: 0,
  ),
  kind: kind,
  capabilities: capabilities,
  blockers: blockers,
  fileCount: 4,
  uncompressedBytes: 800,
  scannedFileCount: 2,
  scannedBytes: 400,
);

final class FakeStExtensionDiagnosisRepository
    implements StExtensionDiagnosisRepository {
  FakeStExtensionDiagnosisRepository(this.action);

  Future<StExtensionDiagnosis?> Function() action;
  int calls = 0;

  @override
  Future<StExtensionDiagnosis?> pickAndDiagnose() {
    calls++;
    return action();
  }
}

Future<void> pumpExtensionDiagnosisApp(
  WidgetTester tester,
  Widget home, {
  double width = 400,
  double height = 900,
  double textScale = 1,
  Map<String, WidgetBuilder> routes = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      routes: routes,
      home: home,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapExtensionDiagnosisAction(
  WidgetTester tester,
  String label,
) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    final scrollable = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    // 懒列表可能已回收上方按钮，先回到起点，再沿明确的列表查找。
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
    await tester.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
