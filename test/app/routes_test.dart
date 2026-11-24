// 验证应用二级路由打开对应页面，并能返回原有会话界面。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/appearance/presentation/pages/appearance_hub_page.dart';
import 'package:nyx/features/appearance/presentation/pages/bubble_layout_page.dart';
import 'package:nyx/features/appearance/presentation/pages/canvas_settings_page.dart';
import 'package:nyx/features/appearance/presentation/pages/custom_style_page.dart';
import 'package:nyx/features/appearance/presentation/pages/typography_settings_page.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';
import 'package:nyx/features/local_assets/presentation/pages/local_assets_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/workshop_resources_page.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/personas/presentation/pages/personas_page.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';
import 'package:nyx/features/studio/presentation/pages/studio_page.dart';

import '../support/memory_model_connection_repository.dart';
import '../support/memory_plugin_package_repository.dart';
import '../support/memory_persona_repository.dart';
import '../support/memory_resource_catalog_repository.dart';

void main() {
  final routes = <String, Type>{
    NyxRoutes.settings: SettingsPage,
    NyxRoutes.characters: LibraryPage,
    NyxRoutes.studio: StudioPage,
    NyxRoutes.modelSettings: ModelSettingsPage,
    NyxRoutes.appearance: AppearanceHubPage,
    NyxRoutes.canvas: CanvasSettingsPage,
    NyxRoutes.bubbleLayout: BubbleLayoutPage,
    NyxRoutes.typography: TypographySettingsPage,
    NyxRoutes.customStyle: CustomStylePage,
    NyxRoutes.lorebooks: WorkshopResourcesPage,
    NyxRoutes.presets: WorkshopResourcesPage,
    NyxRoutes.regex: WorkshopResourcesPage,
    NyxRoutes.plugins: PluginsPage,
    NyxRoutes.quickPhrases: WorkshopResourcesPage,
    NyxRoutes.personas: PersonasPage,
    NyxRoutes.memory: MemorySettingsPage,
    NyxRoutes.localAssets: LocalAssetsPage,
  };

  for (final route in routes.entries) {
    testWidgets('${route.key} opens its page and Back returns to chat', (
      tester,
    ) async {
      final navigator = await _pumpHarness(tester);

      navigator.pushNamed(route.key);
      await tester.pumpAndSettle();

      expect(find.byType(route.value), findsOneWidget);
      expect(tester.takeException(), isNull);

      navigator.pop();
      await tester.pumpAndSettle();

      expect(find.text(_homeLabel), findsOneWidget);
      expect(find.byType(route.value), findsNothing);
    });
  }

  testWidgets('studio modules are nested routes that return to studio', (
    tester,
  ) async {
    final navigator = await _pumpHarness(tester);
    navigator.pushNamed(NyxRoutes.studio);
    await tester.pumpAndSettle();

    await _tap(tester, find.text('世界书'));
    expect(find.byType(WorkshopResourcesPage), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(StudioPage), findsOneWidget);

    await _tap(tester, find.text('预设'));
    expect(find.byType(WorkshopResourcesPage), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(StudioPage), findsOneWidget);
  });

  testWidgets(
    'model settings route starts with the list, not a credential form',
    (tester) async {
      final navigator = await _pumpHarness(tester);
      navigator.pushNamed(NyxRoutes.modelSettings);
      await tester.pumpAndSettle();
      expect(find.text('模型'), findsOneWidget);
      expect(find.text('路由'), findsOneWidget);
      expect(find.text('供应商'), findsOneWidget);
      expect(find.byKey(const Key('connection-base-url')), findsNothing);
      expect(find.text('OpenAI 兼容'), findsNothing);
    },
  );

  testWidgets('appearance editors are nested routes that return to the hub', (
    tester,
  ) async {
    final navigator = await _pumpHarness(tester);
    navigator.pushNamed(NyxRoutes.appearance);
    await tester.pumpAndSettle();

    await _tap(tester, find.widgetWithText(ListTile, '画布与背景'));
    expect(find.byType(CanvasSettingsPage), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(AppearanceHubPage), findsOneWidget);

    await _tap(tester, find.widgetWithText(ListTile, '字体与高亮'));
    expect(find.byType(TypographySettingsPage), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(AppearanceHubPage), findsOneWidget);
  });
}

const _homeLabel = 'route harness';

Future<NavigatorState> _pumpHarness(WidgetTester tester) async {
  final appearance = NyxAppearanceController();
  addTearDown(appearance.dispose);

  late NavigatorState navigator;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            navigator = Navigator.of(context);
            return const Text(_homeLabel);
          },
        ),
      ),
      routes: NyxRoutes.builders(
        appearance: appearance,
        resourceRepository: MemoryResourceCatalogRepository(),
        personaRepository: MemoryPersonaRepository(),
        pluginPackageRepository: MemoryPluginPackageRepository(),
        modelConnectionRepository: MemoryModelConnectionRepository(),
        onImport: () {},
        onImportCharacter: () async => null,
        onSelectCharacter: (character) =>
            navigator.pop<CharacterCard>(character),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return navigator;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}
