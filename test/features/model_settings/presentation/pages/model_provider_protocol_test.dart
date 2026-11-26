// 验证供应商编辑页的快捷预设套用、原生协议选择及思考模式与推理强度保存。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/widgets/model_editor_scaffold.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';
import '../../../../support/pushed_page.dart';

void main() {
  testWidgets('新增供应商套用快捷预设后填充协议地址和模型，且保留已有 API Key', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration();
    await openPushedPage<ModelEditorResult>(
      tester,
      (_) => ModelProviderPage(
        repository: repository,
        configuration: repository.configuration,
      ),
    );

    await tester.enterText(
      find.byKey(const Key('connection-api-key')),
      'sk-synthetic-keep',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('provider-preset-Anthropic Claude')));
    await tester.pumpAndSettle();

    expect(modelFieldText(tester, 'provider-name'), 'Anthropic Claude');
    expect(
      modelFieldText(tester, 'connection-base-url'),
      'https://api.anthropic.com',
    );
    expect(
      modelFieldText(tester, 'connection-api-key'),
      'sk-synthetic-keep',
    );
    expect(find.text('claude-sonnet-4-5'), findsOneWidget);

    await tapModelControl(tester, 'provider-advanced');
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('provider-reasoning-high')));
    await tester.pumpAndSettle();

    await tapModelControl(tester, 'model-editor-save');
    final saved = repository.configuration.providers.single;
    expect(saved.protocol, ModelProtocol.anthropicMessages);
    expect(saved.thinkingMode, ThinkingMode.enabled);
    expect(saved.reasoningEffort, ReasoningEffort.high);
    expect(saved.apiKey, 'sk-synthetic-keep');
    expect(saved.modelIds, contains('claude-sonnet-4-5'));
  });

  testWidgets('编辑已配置思考参数的供应商时自动展开高级区并正确回显', (tester) async {
    final existing = ModelProvider(
      id: 'provider-g',
      name: 'Gemini 服务',
      baseUrl: 'https://generativelanguage.googleapis.com',
      apiKey: 'gm-key',
      modelIds: const ['gemini-2.5-pro'],
      protocol: ModelProtocol.geminiGenerateContent,
      thinkingMode: ThinkingMode.disabled,
      reasoningEffort: ReasoningEffort.low,
    );
    final repository = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(providers: [existing]);
    await openPushedPage<ModelEditorResult>(
      tester,
      (_) => ModelProviderPage(
        repository: repository,
        configuration: repository.configuration,
        provider: existing,
      ),
    );

    expect(find.byKey(const Key('provider-preset-OpenAI')), findsNothing);
    expect(find.byKey(const Key('provider-thinking-mode')), findsOneWidget);
    expect(find.byKey(const Key('provider-reasoning-low')), findsOneWidget);
  });
}
