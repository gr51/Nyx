// 验证本地扩展检查页的只读入口、异步互斥、取消保留、脱敏重试和释放后的迟到结果。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';
import 'package:nyx/features/plugins/presentation/pages/st_extension_diagnosis_page.dart';
import 'package:nyx/features/plugins/presentation/widgets/st_extension_diagnosis_report.dart';

import '../../../../support/st_extension_diagnosis_fixture.dart';

void main() {
  testWidgets('空页仅提供可访问的选择入口，不启动选择器或提供安装运行授权', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final repository = FakeStExtensionDiagnosisRepository(() async => null);
      await pumpExtensionDiagnosisApp(
        tester,
        StExtensionDiagnosisPage(repository: repository),
      );

      expect(find.text('ST 扩展检查'), findsOneWidget);
      expect(find.text('选择扩展 ZIP，查看运行所需的能力。'), findsOneWidget);
      expect(find.byType(StExtensionDiagnosisReport), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        tester.getSemantics(find.widgetWithText(FilledButton, '选择扩展包')),
        isSemantics(label: '选择扩展包', isButton: true, isEnabled: true, hasTapAction: true),
      );
      _expectNoExecutionActions();
      expect(repository.calls, 0);

      await tapExtensionDiagnosisAction(tester, '选择扩展包');
      expect(repository.calls, 1);
      expect(find.text('选择扩展包'), findsOneWidget);
      expect(find.byType(StExtensionDiagnosisReport), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(_liveErrors(), findsNothing);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('检查期间按钮禁用，重复点击不重入，完成后显示摘要和安全声明', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final pending = Completer<StExtensionDiagnosis?>();
      final repository = FakeStExtensionDiagnosisRepository(() => pending.future);
      await pumpExtensionDiagnosisApp(
        tester,
        StExtensionDiagnosisPage(repository: repository),
      );

      await tester.tap(find.text('选择扩展包'));
      // pending 时仅推进一帧，避免等待一直旋转的进度指示器。
      await tester.pump();
      final busy = find.widgetWithText(FilledButton, '检查中…');
      expect(tester.widget<FilledButton>(busy).onPressed, isNull);
      expect(
        tester.getSemantics(busy),
        isSemantics(label: '检查中…', isButton: true, isEnabled: false, hasTapAction: false),
      );
      await tester.tap(busy);
      await tester.tap(busy);
      await tester.pump();
      expect(repository.calls, 1);

      pending.complete(syntheticExtensionDiagnosis());
      await tester.pumpAndSettle();
      expect(find.text('合成扩展甲'), findsOneWidget);
      expect(find.text('暂不能在 Nyx 中运行'), findsOneWidget);
      expect(find.text('需要 SillyTavern 扩展宿主'), findsOneWidget);
      expect(find.text('需要当前未开放的网络访问'), findsOneWidget);
      expect(find.widgetWithText(Chip, '页面 DOM'), findsOneWidget);
      expect(find.widgetWithText(Chip, '网络'), findsOneWidget);
      expect(find.widgetWithText(Chip, '酒馆上下文'), findsOneWidget);
      expect(
        find.text('仅检查本地文件，不安装或执行。静态检查不代表安全认证。'),
        findsOneWidget,
      );
      expect(find.text('重新选择'), findsOneWidget);
      expect(
        tester.getSemantics(find.widgetWithText(FilledButton, '重新选择')),
        isSemantics(label: '重新选择', isButton: true, isEnabled: true, hasTapAction: true),
      );
      expect(find.text('选择扩展 ZIP，查看运行所需的能力。'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      _expectNoExecutionActions();
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('取消静默保留上个报告及其已展开的包信息', (tester) async {
    final diagnosis = syntheticExtensionDiagnosis();
    final repository = FakeStExtensionDiagnosisRepository(() async => diagnosis);
    await pumpExtensionDiagnosisApp(
      tester,
      StExtensionDiagnosisPage(repository: repository),
    );
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    await tapExtensionDiagnosisAction(tester, '包信息');
    expect(find.text('synthetic-required'), findsOneWidget);

    repository.action = () async => null;
    await tapExtensionDiagnosisAction(tester, '重新选择');

    expect(repository.calls, 2);
    expect(
      tester.widget<StExtensionDiagnosisReport>(find.byType(StExtensionDiagnosisReport)).diagnosis,
      same(diagnosis),
    );
    expect(find.text('合成扩展甲'), findsOneWidget);
    expect(find.text('synthetic-required'), findsOneWidget);
    expect(find.text('重新选择'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(_liveErrors(), findsNothing);
  });

  testWidgets('换成新摘要时重新收起包信息，不保留旧包的细节', (tester) async {
    final repository = FakeStExtensionDiagnosisRepository(
      () async => syntheticExtensionDiagnosis(),
    );
    await pumpExtensionDiagnosisApp(
      tester,
      StExtensionDiagnosisPage(repository: repository),
    );
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    await tapExtensionDiagnosisAction(tester, '包信息');
    expect(find.text('synthetic-required'), findsOneWidget);

    repository.action = () async => syntheticExtensionDiagnosis(
      name: '合成扩展乙',
      requiredModules: const ['second-required'],
    );
    await tapExtensionDiagnosisAction(tester, '重新选择');

    expect(find.text('合成扩展乙'), findsOneWidget);
    expect(find.text('合成扩展甲'), findsNothing);
    expect(find.text('synthetic-required'), findsNothing);
    expect(find.text('second-required'), findsNothing);
    expect(find.text('类型'), findsNothing);
    await tapExtensionDiagnosisAction(tester, '包信息');
    expect(find.text('second-required'), findsOneWidget);
  });

  for (final failure in <String, (Object, String)>{
    '已知领域错误': (
      const PluginPackageException('manifest', _privateError),
      '扩展包内容无法识别',
    ),
    '未知领域错误': (
      const PluginPackageException('private-code', _privateError),
      '扩展包诊断失败，请重试',
    ),
    '意外异常': (
      StateError(_privateError),
      '扩展包诊断失败，请重试',
    ),
  }.entries) {
    testWidgets('${failure.key}显示简短 liveRegion 错误并可重试，不泄漏异常或 URL', (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final repository = FakeStExtensionDiagnosisRepository(() async {
          throw failure.value.$1;
        });
        await pumpExtensionDiagnosisApp(
          tester,
          StExtensionDiagnosisPage(repository: repository),
        );
        await tapExtensionDiagnosisAction(tester, '选择扩展包');

        final error = failure.value.$2;
        expect(error.length, lessThan(40));
        expect(find.text(error), findsOneWidget);
        expect(_liveErrors(), findsOneWidget);
        expect(
          tester.getSemantics(find.text(error)),
          isSemantics(label: error, isLiveRegion: true),
        );
        expect(find.textContaining('private'), findsNothing);
        expect(find.textContaining('https://'), findsNothing);
        expect(find.textContaining('Bad state'), findsNothing);
        expect(
          tester.getSemantics(find.widgetWithText(FilledButton, '重试')),
          isSemantics(label: '重试', isButton: true, isEnabled: true, hasTapAction: true),
        );

        repository.action = () async => syntheticExtensionDiagnosis();
        await tapExtensionDiagnosisAction(tester, '重试');
        expect(repository.calls, 2);
        expect(find.text('合成扩展甲'), findsOneWidget);
        expect(find.text(error), findsNothing);
        expect(_liveErrors(), findsNothing);
        expect(find.text('重试'), findsNothing);
        _expectNoExecutionActions();
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets('重选失败保留旧报告，重试取消后静默清除错误', (tester) async {
    final repository = FakeStExtensionDiagnosisRepository(
      () async => syntheticExtensionDiagnosis(),
    );
    await pumpExtensionDiagnosisApp(
      tester,
      StExtensionDiagnosisPage(repository: repository),
    );
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    repository.action = () async => throw StateError(_privateError);
    await tapExtensionDiagnosisAction(tester, '重新选择');
    expect(find.text('合成扩展甲'), findsOneWidget);
    expect(find.text('扩展包诊断失败，请重试'), findsOneWidget);

    repository.action = () async => null;
    await tapExtensionDiagnosisAction(tester, '重试');
    expect(repository.calls, 3);
    expect(find.text('合成扩展甲'), findsOneWidget);
    expect(find.text('重新选择'), findsOneWidget);
    expect(_liveErrors(), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  for (final outcome in ['成功', '领域失败', '意外失败']) {
    testWidgets('页面 dispose 后迟到$outcome不会报错或污染再次打开的页面', (tester) async {
      final pending = Completer<StExtensionDiagnosis?>();
      final repository = FakeStExtensionDiagnosisRepository(() => pending.future);
      await pumpExtensionDiagnosisApp(
        tester,
        StExtensionDiagnosisPage(repository: repository),
      );
      await tester.tap(find.text('选择扩展包'));
      await tester.pump();
      expect(repository.calls, 1);
      await tester.pumpWidget(const SizedBox.shrink());

      switch (outcome) {
        case '成功':
          pending.complete(syntheticExtensionDiagnosis(name: '迟到摘要'));
        case '领域失败':
          pending.completeError(const PluginPackageException('manifest', _privateError));
        default:
          pending.completeError(StateError(_privateError));
      }
      await tester.pump();
      expect(tester.takeException(), isNull);

      await pumpExtensionDiagnosisApp(
        tester,
        StExtensionDiagnosisPage(
          repository: FakeStExtensionDiagnosisRepository(() async => null),
        ),
      );
      expect(find.text('选择扩展包'), findsOneWidget);
      expect(find.text('迟到摘要'), findsNothing);
      expect(find.byType(StExtensionDiagnosisReport), findsNothing);
      expect(_liveErrors(), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

const _privateError = 'private-source https://private.invalid/extension?secret=hidden';

Finder _liveErrors() => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.liveRegion == true,
);

void _expectNoExecutionActions() {
  for (final label in ['安装', '安装 .tpg', '运行', '授权', '同意权限并安装']) {
    expect(find.text(label), findsNothing);
  }
  expect(find.byType(Switch), findsNothing);
  expect(find.byType(AlertDialog), findsNothing);
}
