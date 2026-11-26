// 验证静态扩展摘要的折叠交互、安全声明和窄屏大字长清单的滚动布局。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';
import 'package:nyx/features/plugins/presentation/pages/st_extension_diagnosis_page.dart';
import 'package:nyx/features/plugins/presentation/widgets/st_extension_diagnosis_report.dart';

import '../../../../support/st_extension_diagnosis_fixture.dart';

void main() {
  testWidgets('包信息默认收起，语义为按钮，点击可展开并再次收起', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpExtensionDiagnosisApp(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: StExtensionDiagnosisReport(
              diagnosis: syntheticExtensionDiagnosis(),
            ),
          ),
        ),
      );

      expect(find.text('合成扩展甲'), findsOneWidget);
      expect(find.text('类型'), findsNothing);
      expect(find.text('synthetic-required'), findsNothing);
      expect(
        tester.getSemantics(find.text('包信息')),
        isSemantics(label: '包信息', isButton: true, isExpanded: false, hasTapAction: true),
      );

      await tapExtensionDiagnosisAction(tester, '包信息');
      expect(
        tester.getSemantics(find.text('包信息')),
        isSemantics(label: '包信息', isButton: true, isExpanded: true, hasTapAction: true),
      );
      for (final value in [
        '页面扩展',
        '4 个，扫描 2 个',
        'synthetic-version-1',
        'synthetic-required',
        'synthetic-optional',
        'synthetic-dependency',
      ]) {
        expect(find.text(value), findsOneWidget);
      }
      expect(find.byType(TextField), findsNothing);
      await tapExtensionDiagnosisAction(tester, '包信息');
      expect(find.text('类型'), findsNothing);
      expect(find.text('synthetic-required'), findsNothing);
      expect(find.text('合成扩展甲'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('阻塞原因与依赖均为只读摘要，并明确静态检查不是安全认证', (tester) async {
    await pumpExtensionDiagnosisApp(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: StExtensionDiagnosisReport(
            diagnosis: syntheticExtensionDiagnosis(
              blockers: StExtensionBlocker.values,
              capabilities: StExtensionCapability.values,
            ),
          ),
        ),
      ),
      height: 1800,
    );

    for (final label in [
      '需要 SillyTavern 扩展宿主',
      '依赖酒馆页面结构或 jQuery',
      '需要当前未开放的网络访问',
      '需要配套 Node 服务端',
      '依赖的模块或扩展尚未解析',
      '尚未验证要求的酒馆版本',
      '包含无法静态检查的动态代码',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in [
      '页面 DOM', 'jQuery', '网络', 'Node 接口', '酒馆上下文', '事件',
      '模型生成', '提示词注入', '斜杠命令', '扩展设置', '世界书',
      '消息读写', '宏', '模板', '分词器', '动态代码',
    ]) {
      expect(find.widgetWithText(Chip, label), findsOneWidget);
    }
    expect(find.byType(Chip), findsNWidgets(StExtensionCapability.values.length));
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(
      find.text('仅检查本地文件，不安装或执行。静态检查不代表安全认证。'),
      findsOneWidget,
    );
    expect(find.text('暂不能在 Nyx 中运行'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320px 双倍文字与长合成清单值可滚动到底再收起，无 overflow', (tester) async {
    final longName = List.filled(12, '合成扩展名称').join();
    final required = List.filled(36, 'synthetic_required_module').join('_');
    final optional = List.filled(36, 'synthetic_optional_module').join('_');
    final dependency = List.filled(36, 'synthetic_dependency').join('_');
    final version = List.filled(20, 'synthetic-version').join('-');
    final repository = FakeStExtensionDiagnosisRepository(
      () async => syntheticExtensionDiagnosis(
        name: longName,
        minimumClientVersion: version,
        requiredModules: [required],
        optionalModules: [optional],
        extensionDependencies: [dependency],
        blockers: StExtensionBlocker.values,
        capabilities: StExtensionCapability.values,
      ),
    );
    await pumpExtensionDiagnosisApp(
      tester,
      StExtensionDiagnosisPage(repository: repository),
      width: 320,
      height: 640,
      textScale: 2,
    );
    await tapExtensionDiagnosisAction(tester, '选择扩展包');
    expect(tester.takeException(), isNull);
    await tapExtensionDiagnosisAction(tester, '包信息');
    expect(tester.takeException(), isNull);

    final scrollable = find.descendant(
      of: find.byType(StExtensionDiagnosisPage),
      matching: find.byType(Scrollable),
    );
    for (final value in [version, required, optional, dependency]) {
      final target = find.text(value);
      expect(target, findsOneWidget);
      await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
      await tester.pumpAndSettle();
      // 长值本身可高于视口，检查可见区域相交，不要求文字中心落在屏幕内。
      expect(
        tester.getRect(target).overlaps(tester.getRect(find.byType(ListView))),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    }
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, greaterThan(0));

    await tapExtensionDiagnosisAction(tester, '包信息');
    expect(find.text(dependency), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(longName));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text(longName)).overlaps(tester.getRect(find.byType(ListView))),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    repository.action = () async => throw StateError(
      'private-source https://private.invalid/long-synthetic-error',
    );
    await tapExtensionDiagnosisAction(tester, '重新选择');
    expect(find.text('扩展包诊断失败，请重试'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.text(longName), findsOneWidget);
    expect(tester.takeException(), isNull);
    repository.action = () async => null;
    await tapExtensionDiagnosisAction(tester, '重试');
    expect(find.text('扩展包诊断失败，请重试'), findsNothing);
    expect(find.text(longName), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
