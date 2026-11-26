// 验证真实会话插件导航仅展示会话授权，即使全局诊断可用也不暴露工坊诊断管理入口。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/routes.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/plugins/presentation/pages/st_extension_diagnosis_page.dart';
import 'package:nyx/features/stories/presentation/pages/chat_plugins_page.dart';
import 'package:nyx/features/stories/presentation/services/chat_session_settings_routes.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_persona_repository.dart';
import '../../../../support/memory_plugin_package_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/st_extension_diagnosis_fixture.dart';

void main() {
  for (final hasInstalled in [false, true]) {
    testWidgets('会话插件页${hasInstalled ? '有已安装包' : '为空'}时均不显示全局检查管理入口', (tester) async {
      final appearance = NyxAppearanceController();
      final transport = MemoryChatGenerationRepository();
      final connections = MemoryModelConnectionRepository();
      final model = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: MemoryChatSessionRepository(),
        initialCharacter: const CharacterCard(
          id: 'synthetic-diagnosis-scope',
          name: '合成会话角色',
          description: '',
          tags: [],
          openingMessage: '',
        ),
      );
      await model.ready;
      await model.flush();
      addTearDown(() async {
        model.dispose();
        await model.flush();
        await transport.dispose();
        appearance.dispose();
      });
      final packages = MemoryPluginPackageRepository();
      if (hasInstalled) packages.installed.add(samplePluginInstallation());
      final diagnosis = FakeStExtensionDiagnosisRepository(
        () async => syntheticExtensionDiagnosis(),
      );
      // 同时注册全局诊断路由，确保会话入口不会借用工坊页面。
      final routes = NyxRoutes.builders(
        appearance: appearance,
        resourceRepository: MemoryResourceCatalogRepository(),
        pluginPackageRepository: packages,
        stExtensionDiagnosisRepository: diagnosis,
        personaRepository: MemoryPersonaRepository(),
        modelConnectionRepository: connections,
        onImport: () {},
        onImportCharacter: () async => null,
        onSelectCharacter: (_) {},
      );
      expect(routes.containsKey(NyxRoutes.extensionDiagnosis), isTrue);
      await pumpExtensionDiagnosisApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                ChatSessionSettingsRoutes.openPlugins(
                  context: context,
                  model: model,
                  repository: packages,
                  defaults: appearance.value,
                ),
              ),
              child: const Text('打开会话插件'),
            ),
          ),
        ),
        routes: routes,
      );
      final revision = model.currentSession!.revision;
      await tapExtensionDiagnosisAction(tester, '打开会话插件');

      expect(find.byType(ChatPluginsPage), findsOneWidget);
      expect(find.text('会话插件'), findsOneWidget);
      expect(
        find.text(hasInstalled ? '本地插件' : '暂无插件，可在工坊安装'),
        findsOneWidget,
      );
      expect(find.byType(PluginsPage), findsNothing);
      expect(find.byType(StExtensionDiagnosisPage), findsNothing);
      expect(find.byTooltip('检查 ST 扩展'), findsNothing);
      expect(find.byIcon(Icons.fact_check_outlined), findsNothing);
      expect(find.text('ST 扩展检查'), findsNothing);
      expect(find.text('选择扩展包'), findsNothing);
      expect(find.text('安装 .tpg'), findsNothing);
      expect(find.text('卸载'), findsNothing);
      expect(diagnosis.calls, 0);
      expect(packages.previews, 0);
      expect(packages.confirms, 0);
      expect(packages.removals, 0);
      expect(model.currentSession!.pluginGrants, isEmpty);
      expect(model.currentSession!.revision, revision);
      expect(transport.calls, isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('打开会话插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
