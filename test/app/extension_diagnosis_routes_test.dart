// 验证扩展检查路由按仓库能力注册，并由工坊导航到注入的只读诊断页面。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/plugins/domain/repositories/st_extension_diagnosis_repository.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/plugins/presentation/pages/st_extension_diagnosis_page.dart';

import '../support/memory_model_connection_repository.dart';
import '../support/memory_persona_repository.dart';
import '../support/memory_plugin_package_repository.dart';
import '../support/memory_resource_catalog_repository.dart';
import '../support/st_extension_diagnosis_fixture.dart';

void main() {
  testWidgets('未提供诊断仓库时不注册路由，工坊也不显示入口', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    final packages = MemoryPluginPackageRepository();
    final routes = _routes(appearance, packages);
    expect(routes.containsKey(NyxRoutes.extensionDiagnosis), isFalse);

    await pumpExtensionDiagnosisApp(
      tester,
      _routeHome(NyxRoutes.plugins),
      routes: routes,
    );
    await tapExtensionDiagnosisAction(tester, '打开目标页面');

    expect(find.byType(PluginsPage), findsOneWidget);
    expect(find.byTooltip('检查 ST 扩展'), findsNothing);
    expect(find.byType(StExtensionDiagnosisPage), findsNothing);
    expect(find.text('安装 .tpg'), findsOneWidget);
    expect(packages.previews, 0);
    expect(packages.confirms, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('提供仓库时注册命名路由，页面实际选择只调用注入的 fake', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    final packages = MemoryPluginPackageRepository();
    final repository = FakeStExtensionDiagnosisRepository(
      () async => syntheticExtensionDiagnosis(name: '路由合成摘要'),
    );
    final routes = _routes(appearance, packages, diagnosis: repository);
    expect(routes.containsKey(NyxRoutes.extensionDiagnosis), isTrue);
    await pumpExtensionDiagnosisApp(
      tester,
      _routeHome(NyxRoutes.extensionDiagnosis),
      routes: routes,
    );
    await tapExtensionDiagnosisAction(tester, '打开目标页面');

    expect(find.byType(StExtensionDiagnosisPage), findsOneWidget);
    expect(
      tester.widget<StExtensionDiagnosisPage>(find.byType(StExtensionDiagnosisPage)).repository,
      same(repository),
    );
    expect(repository.calls, 0);
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    expect(repository.calls, 1);
    expect(find.text('路由合成摘要'), findsOneWidget);
    expect(packages.previews, 0);
    expect(packages.confirms, 0);
    expect(packages.lastGrants, isNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('打开目标页面'), findsOneWidget);
    expect(find.byType(StExtensionDiagnosisPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('工坊可选入口导航到同一 fake 诊断页，返回后保持原插件列表', (tester) async {
    final appearance = NyxAppearanceController();
    addTearDown(appearance.dispose);
    final packages = MemoryPluginPackageRepository()
      ..installed.add(samplePluginInstallation());
    final repository = FakeStExtensionDiagnosisRepository(
      () async => syntheticExtensionDiagnosis(name: '工坊合成摘要'),
    );
    await pumpExtensionDiagnosisApp(
      tester,
      _routeHome(NyxRoutes.plugins),
      routes: _routes(appearance, packages, diagnosis: repository),
    );
    await tapExtensionDiagnosisAction(tester, '打开目标页面');
    expect(find.text('本地插件'), findsOneWidget);

    await tester.tap(find.byTooltip('检查 ST 扩展'));
    await tester.pumpAndSettle();
    expect(find.byType(StExtensionDiagnosisPage), findsOneWidget);
    expect(repository.calls, 0);
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    expect(repository.calls, 1);
    expect(find.text('工坊合成摘要'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('所需权限'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PluginsPage), findsOneWidget);
    expect(find.text('本地插件'), findsOneWidget);
    expect(packages.installed, hasLength(1));
    expect(packages.previews, 0);
    expect(packages.confirms, 0);
    expect(packages.removals, 0);
    expect(packages.lastGrants, isNull);
    expect(tester.takeException(), isNull);
  });
}

Widget _routeHome(String route) => Scaffold(
  body: Builder(
    builder: (context) => TextButton(
      onPressed: () => Navigator.of(context).pushNamed(route),
      child: const Text('打开目标页面'),
    ),
  ),
);

Map<String, WidgetBuilder> _routes(
  NyxAppearanceController appearance,
  MemoryPluginPackageRepository packages, {
  StExtensionDiagnosisRepository? diagnosis,
}) => NyxRoutes.builders(
  appearance: appearance,
  resourceRepository: MemoryResourceCatalogRepository(),
  pluginPackageRepository: packages,
  stExtensionDiagnosisRepository: diagnosis,
  personaRepository: MemoryPersonaRepository(),
  modelConnectionRepository: MemoryModelConnectionRepository(),
  onImport: () {},
  onImportCharacter: () async => null,
  onSelectCharacter: (_) {},
);
