// 复用模型配置的合成供应商、路由和测试宿主，不访问真实凭据或接口。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';

import 'memory_model_connection_repository.dart';

const testReferenceA = ModelReference(
  providerId: 'provider-a',
  modelId: 'model-a',
);
const testReferenceB = ModelReference(
  providerId: 'provider-b',
  modelId: 'model-b',
);

ModelConfiguration modelConfigurationFixture({
  bool withGroup = false,
  ModelTarget? currentTarget,
}) => ModelConfiguration(
  providers: [
    ModelProvider(
      id: 'provider-a',
      name: '合成服务甲',
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'test-key-a',
      modelIds: ['model-a', 'group/remote-route'],
    ),
    ModelProvider(
      id: 'provider-b',
      name: '合成服务乙',
      baseUrl: 'https://other.invalid/v1',
      apiKey: 'test-key-b',
      modelIds: ['model-b'],
    ),
  ],
  groups: [
    if (withGroup)
      ModelRoutingGroup(
        id: 'route-a',
        name: '合成路由',
        members: [testReferenceA, testReferenceB],
        picked: testReferenceA,
      ),
  ],
  currentTarget: currentTarget,
);

Future<void> pumpModelSettings(
  WidgetTester tester,
  MemoryModelConnectionRepository repository, {
  Size size = const Size(360, 800),
  double textScale = 1,
  ValueChanged<ModelConfiguration>? onChanged,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ModelSettingsPage(
                  repository: repository,
                  onChanged: onChanged,
                ),
              ),
            ),
            child: const Text('打开配置'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开配置'));
  await tester.pumpAndSettle();
}

Future<void> openNewProvider(WidgetTester tester) async {
  await tester.tap(find.text('供应商'));
  await tester.pumpAndSettle();
  await tapModelControl(tester, 'model-settings-add');
}

Future<void> fillModelSettings(
  WidgetTester tester, {
  bool withModel = true,
}) async {
  for (final entry in {
    'provider-name': '合成服务',
    'connection-base-url': 'https://example.invalid/v1',
    'connection-api-key': 'test-key',
  }.entries) {
    final target = find.byKey(Key(entry.key));
    await tester.ensureVisible(target);
    await tester.enterText(target, entry.value);
    await tester.pump();
  }
  if (withModel) {
    await tapModelControl(tester, 'provider-add-models');
    await tester.enterText(
      find.byKey(const Key('model-picker-manual')),
      'manual-model',
    );
    await tapModelControl(tester, 'model-picker-add-manual');
    await tapModelControl(tester, 'model-picker-confirm');
  }
}

Future<void> tapModelControl(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.tap(target);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

String modelFieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;
