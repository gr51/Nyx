// 验证模型配置在窄屏大字、深浅主题、安全区与键盘下的布局和操作可达性。
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_tester.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';

import '../../../../support/memory_model_connection_repository.dart';

final _longId = 'vendor/${List.filled(16, 'long-model-').join()}';
final _provider = ModelProvider(
  id: 'provider-long',
  name: List.filled(12, '长名称').join(),
  baseUrl: 'https://api.openai.com/v1',
  apiKey: 'synthetic-key',
  modelIds: [_longId],
  headers: const {'X-Long-Request-Header': 'synthetic-value'},
);
final _reference = ModelReference(providerId: _provider.id, modelId: _longId);

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  required NyxTheme theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.view.resetViewPadding();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  await tester.pumpWidget(MaterialApp(theme: buildNyxTheme(theme), home: home));
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester tester, String key, {bool settle = true}) async {
  final target = find.byKey(Key(key));
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 160,
      scrollable: find.byType(Scrollable).first);
  }
  await _reveal(tester, target);
  await tester.tap(target);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  for (final theme in [NyxTheme.paperInk, NyxTheme.darkStar]) {
    testWidgets('${theme.name}：长名称列表与用途分配在键盘下仍可滚动', (tester) async {
      final repository = MemoryModelConnectionRepository()
        ..configuration = ModelConfiguration(
          providers: [_provider],
          groups: [
            ModelRoutingGroup(
              id: 'long-route',
              name: List.filled(10, '路由').join(),
              members: [_reference],
              picked: _reference,
            ),
          ],
          currentTarget: DirectModelTarget(_reference),
        );
      await _pump(
        tester,
        ModelSettingsPage(repository: repository),
        theme: theme,
      );
      final search = find.byKey(const Key('model-settings-search'));
      await tester.tap(search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(search, 'long-model');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(_longId));
      expect(tester.takeException(), isNull);
      await tester.enterText(search, '');
      FocusManager.instance.primaryFocus?.unfocus();
      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      await _tap(tester, 'model-settings-purposes');
      await tester.tap(find.byKey(const ValueKey('model-purpose:summary')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(_longId));
      await tester.tap(find.text(_longId));
      await tester.pumpAndSettle();
      expect(
        repository.configuration.purposeTargets.values,
        contains(DirectModelTarget(_reference)),
      );
      expect(find.textContaining('已保存'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('供应商'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('供应商操作'));
      await tester.pumpAndSettle();
      expect(find.text('复制为新项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${theme.name}：供应商协议不截断，密钥操作与测试结果可达', (tester) async {
      final testerService = _ConnectionTester();
      final repository = MemoryModelConnectionRepository()
        ..configuration = ModelConfiguration(providers: [_provider]);
      await _pump(
        tester,
        ModelProviderPage(
          repository: repository,
          configuration: repository.configuration,
          provider: _provider,
          connectionTester: testerService,
        ),
        theme: theme,
      );
      for (final label in ['OpenAI 兼容', 'Anthropic', 'Gemini']) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(label),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      }
      final getKey = find.byKey(const Key('connection-get-key'));
      await tester.ensureVisible(getKey);
      expect(tester.getSize(getKey).height, greaterThanOrEqualTo(48));
      final key = find.byKey(const Key('connection-api-key'));
      await _reveal(tester, key);
      await tester.tap(key);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('显示 API Key'));
      await tester.tap(find.byTooltip('显示 API Key'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(key).obscureText, isFalse);
      expect(
        tester.getSize(find.byTooltip('隐藏 API Key')).height,
        greaterThanOrEqualTo(48),
      );
      await _tap(tester, 'provider-test-connection', settle: false);
      expect(testerService.starts, 1);
      await _tap(tester, 'provider-test-cancel');
      expect(testerService.run.cancelled, isTrue);
      await _tap(tester, 'provider-test-connection', settle: false);
      testerService.run.resultValue.complete(
        const ModelConnectionTestFailure(
          ModelConnectionTestFailureKind.unauthorized,
          summary: '检查控制台密钥权限，修改 API Key 后重新测试。',
        ),
      );
      await tester.pumpAndSettle();
      final failure = find.textContaining('检查控制台密钥权限');
      await tester.ensureVisible(failure);
      expect(tester.widget<Text>(failure).maxLines, isNull);
      await _tap(tester, 'provider-header-add');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

class _ConnectionTester implements ModelConnectionTester {
  var starts = 0;
  late _ConnectionRun run;

  @override
  ModelConnectionTestRun start(ModelConnection connection) {
    starts++;
    return run = _ConnectionRun();
  }
}

class _ConnectionRun implements ModelConnectionTestRun {
  final resultValue = Completer<ModelConnectionTestResult?>();
  bool cancelled = false;

  @override
  Future<ModelConnectionTestResult?> get result => resultValue.future;

  @override
  void cancel() {
    cancelled = true;
    if (!resultValue.isCompleted) resultValue.complete(null);
  }
}
