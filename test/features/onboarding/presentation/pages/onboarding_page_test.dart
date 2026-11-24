// 验证首次引导的可访问操作、简洁文案与失败恢复。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/onboarding/presentation/pages/onboarding_page.dart';
import 'package:nyx/features/onboarding/presentation/view_models/onboarding_view_model.dart';

import '../../../../support/memory_onboarding_repository.dart';

void main() {
  for (final preset in NyxTheme.allPresets) {
    testWidgets('${preset.name} 在 320dp 两倍字号下所有引导操作可达', (tester) async {
      final repository = MemoryOnboardingRepository();
      final model = _model(repository);
      addTearDown(model.dispose);
      await model.load();
      await _pumpPage(
        tester,
        model: model,
        preset: preset,
        size: const Size(320, 640),
        textScale: 2,
      );
      expect(find.text('欢迎来到 Nyx'), findsOneWidget);
      expect(find.text('选择角色'), findsOneWidget);
      for (final key in [
        OnboardingPage.skipKey,
        OnboardingPage.importKey,
        OnboardingPage.browseKey,
        OnboardingPage.modelKey,
        OnboardingPage.continueKey,
      ]) {
        final action = find.byKey(key);
        await tester.scrollUntilVisible(action, 120);
        await tester.pumpAndSettle();
        if (key == OnboardingPage.modelKey) {
          expect(find.text('连接模型'), findsOneWidget);
        }
        expect(action.hitTestable(), findsOneWidget);
        expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
        expect(tester.takeException(), isNull);
      }
      expect(
        repository.completed,
        isFalse,
        reason: 'Simply viewing does not complete setup',
      );
      expect(tester.binding.transientCallbackCount, 0);
    });
  }

  testWidgets('普通手机只强调进入操作，模型配置始终有明确入口', (tester) async {
    final model = _model(MemoryOnboardingRepository());
    addTearDown(model.dispose);
    await model.load();
    var modelRequests = 0;
    await _pumpPage(
      tester,
      model: model,
      onConfigureModel: () => modelRequests++,
    );
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('配置模型'), findsOneWidget);
    expect(find.text('配置模型并选择角色后即可对话。'), findsOneWidget);
    await _tap(tester, OnboardingPage.modelKey);
    expect(modelRequests, 1);
    model.setConfiguredModel('manual-model');
    await tester.pumpAndSettle();
    expect(find.text('已配置 manual-model'), findsOneWidget);
    expect(find.text('修改模型配置'), findsOneWidget);
  });

  testWidgets('引导有可读按钮名称，键盘可以打开角色导入', (tester) async {
    final model = _model(MemoryOnboardingRepository());
    addTearDown(model.dispose);
    await model.load();
    var imports = 0;
    await _pumpPage(tester, model: model, onImport: () => imports++);
    for (final entry in [
      (OnboardingPage.skipKey, '跳过引导'),
      (OnboardingPage.importKey, '导入角色卡'),
      (OnboardingPage.browseKey, '浏览角色'),
      (OnboardingPage.modelKey, '配置模型'),
      (OnboardingPage.continueKey, '进入 Nyx'),
    ]) {
      await tester.ensureVisible(find.byKey(entry.$1));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(entry.$1)).label,
        contains(entry.$2),
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(imports, 1);
  });

  testWidgets('完成记录保存失败有重试说明，重试后才完成引导', (tester) async {
    final repository = MemoryOnboardingRepository()..failSave = true;
    final model = _model(repository);
    addTearDown(model.dispose);
    await model.load();
    await _pumpPage(tester, model: model);
    await _tap(tester, OnboardingPage.continueKey);
    expect(repository.completed, isFalse);
    expect(find.textContaining('无法保存引导状态。请重试'), findsOneWidget);
    repository.failSave = false;
    await _tap(tester, OnboardingPage.continueKey);
    expect(repository.completed, isTrue);
    expect(model.phase, OnboardingPhase.complete);
    expect(find.textContaining('无法保存引导状态'), findsNothing);
  });
}

OnboardingViewModel _model(MemoryOnboardingRepository repository) =>
    OnboardingViewModel(
      repository: repository,
      loadConfiguredModel: () async => null,
    );

Future<void> _pumpPage(
  WidgetTester tester, {
  required OnboardingViewModel model,
  NyxTheme preset = NyxTheme.paperInk,
  Size size = const Size(360, 800),
  double textScale = 1,
  VoidCallback? onImport,
  VoidCallback? onConfigureModel,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(preset),
      home: Scaffold(
        body: OnboardingPage(
          viewModel: model,
          onImport: onImport ?? () {},
          onBrowse: () {},
          onConfigureModel: onConfigureModel ?? () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final target = find.byKey(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
