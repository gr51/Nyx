// 验证模型列表、供应商保存返回、引用删除和路由编辑的完整交互。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_routing_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  ModelProvider emptyProvider(String id) => ModelProvider(
    id: id,
    name: '合成供应商 $id',
    baseUrl: 'https://example.invalid/v1',
    apiKey: 'synthetic-key',
    modelIds: const [],
  );

  testWidgets('已有单个供应商但无模型，空态直接编辑该供应商', (tester) async {
    final provider = emptyProvider('provider-empty');
    final repository = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(providers: [provider]);
    await pumpModelSettings(tester, repository);
    expect(find.text('添加供应商'), findsNothing);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ModelProviderPage>(find.byType(ModelProviderPage)).provider,
      same(provider),
    );
    expect(repository.fetchAttempts, 0);
    expect(repository.saveAttempts, 0);
    expect(repository.configuration.currentTarget, isNull);
  });

  testWidgets('多个零模型供应商引导到管理列表，不擅自选择供应商', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(
        providers: [emptyProvider('a'), emptyProvider('b')],
      );
    await pumpModelSettings(tester, repository);
    await tester.tap(find.text('管理供应商'));
    await tester.pumpAndSettle();
    expect(find.text('合成供应商 a'), findsOneWidget);
    expect(find.text('合成供应商 b'), findsOneWidget);
    expect(find.byType(ModelProviderPage), findsNothing);
    expect(repository.fetchAttempts, 0);
    expect(repository.saveAttempts, 0);
  });

  for (final count in [0, 1, 2]) {
    testWidgets('无模型的路由入口按$count个供应商提供恢复路径', (tester) async {
      final repository = MemoryModelConnectionRepository()
        ..configuration = ModelConfiguration(
          providers: [for (var i = 0; i < count; i++) emptyProvider('$i')],
        );
      await pumpModelSettings(tester, repository);
      await tester.tap(find.text('路由'));
      await tester.pumpAndSettle();
      expect(find.text('先添加模型，再创建路由'), findsOneWidget);
      await tapModelControl(tester, 'model-settings-add');
      expect(find.byType(ModelRoutingPage), findsNothing);
      if (count < 2) {
        expect(find.byType(ModelProviderPage), findsOneWidget);
      } else {
        expect(find.text('合成供应商 0'), findsOneWidget);
        expect(find.text('合成供应商 1'), findsOneWidget);
      }
      expect(repository.fetchAttempts, 0);
      expect(repository.saveAttempts, 0);
    });
  }

  testWidgets('直接打开空路由编辑页时不进入空选择器，返回仍保护草稿', (tester) async {
    final repository = MemoryModelConnectionRepository();
    await pumpModelSettings(tester, repository);
    final context = tester.element(find.byType(ModelSettingsPage));
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ModelRoutingPage(
            repository: repository,
            configuration: repository.configuration,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('routing-name')), '草稿路由');
    await tapModelControl(tester, 'routing-add-members');
    expect(find.text('先添加模型'), findsOneWidget);
    expect(find.byKey(const Key('model-picker-search')), findsNothing);
    await tester.tap(find.text('返回模型配置'));
    await tester.pumpAndSettle();
    expect(find.text('放弃更改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(modelFieldText(tester, 'routing-name'), '草稿路由');
    expect(repository.saveAttempts, 0);
    expect(repository.fetchAttempts, 0);
  });

  testWidgets('首页三标签是列表，选择模型或路由不获取目录', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(withGroup: true);
    await pumpModelSettings(tester, repository);
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('路由'), findsOneWidget);
    expect(find.text('供应商'), findsOneWidget);
    expect(find.byKey(const Key('connection-base-url')), findsNothing);
    await tester.tap(find.text('group/remote-route'));
    await tester.pumpAndSettle();
    expect(repository.configuration.currentTarget, isA<DirectModelTarget>());
    await tester.tap(find.text('合成路由'));
    await tester.pumpAndSettle();
    expect(
      repository.configuration.currentTarget,
      const RoutingModelTarget('route-a'),
    );
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(repository.fetchAttempts, 0);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });

  testWidgets('保存期间拦截返回和重复提交，供应商保存只回列表且不自动选中', (tester) async {
    final barrier = Completer<void>();
    final repository = MemoryModelConnectionRepository()
      ..saveBarrier = barrier.future;
    var notifications = 0;
    await pumpModelSettings(
      tester,
      repository,
      onChanged: (_) => notifications++,
    );
    await openNewProvider(tester);
    await fillModelSettings(tester);
    final submit = tester
        .widget<IconButton>(find.byKey(const Key('model-editor-save')))
        .onPressed!;
    submit();
    submit();
    await tester.pump();
    expect(repository.saveAttempts, 1);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(ModelProviderPage), findsOneWidget);
    expect(notifications, 0);
    barrier.complete();
    await tester.pumpAndSettle();
    expect(notifications, 1);
    expect(find.byType(ModelProviderPage), findsNothing);
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(repository.configuration.currentTarget, isNull);
    expect(find.text('合成服务'), findsOneWidget);
    expect(repository.fetchAttempts, 0);
    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('manual-model'));
    await tester.pumpAndSettle();
    expect(repository.configuration.currentTarget, isA<DirectModelTarget>());
    expect(notifications, 2);
  });

  testWidgets('供应商删除引用先给编辑路由入口，不级联删除', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(withGroup: true);
    await pumpModelSettings(tester, repository);
    await tester.tap(find.text('供应商'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('供应商操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('先移除路由引用'), findsOneWidget);
    expect(repository.saveAttempts, 0);
    await tester.tap(find.text('合成路由'));
    await tester.pumpAndSettle();
    expect(find.byType(ModelRoutingPage), findsOneWidget);
    expect(repository.configuration.providers, hasLength(2));
  });

  testWidgets('删除当前供应商要求明确清除，一次提交删除及选择', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(
        currentTarget: const DirectModelTarget(testReferenceA),
      );
    await pumpModelSettings(tester, repository);
    await tester.tap(find.text('供应商'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('供应商操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('model-delete-confirm')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('清除当前选择'));
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-delete-confirm');
    expect(repository.configuration.providers, hasLength(1));
    expect(repository.configuration.currentTarget, isNull);
    expect(repository.saveAttempts, 1);
  });

  testWidgets('跨供应商路由添加、按钮排序、显式手动选择与保存', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture();
    await pumpModelSettings(tester, repository);
    await tester.tap(find.text('路由'));
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-settings-add');
    final nameField = find.byKey(const Key('routing-name'));
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, '合成路由');
    await tapModelControl(tester, 'routing-add-members');
    await tester.ensureVisible(
      find.byKey(const ValueKey('model-choice:provider-a:model-a')),
    );
    final memberChoiceA = find.byKey(
      const ValueKey('model-choice:provider-a:model-a'),
    );
    expect(memberChoiceA, findsOneWidget);
    await tester.tap(memberChoiceA);
    await tester.pumpAndSettle();
    expect(find.text('添加（1）'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('model-choice:provider-b:model-b')),
    );
    await tester.tap(
      find.byKey(const ValueKey('model-choice:provider-b:model-b')),
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('model-picker-confirm')))
          .onPressed,
      isNotNull,
    );
    await tapModelControl(tester, 'model-picker-confirm');
    expect(find.byType(Dialog), findsNothing);
    final memberB = find.byKey(
      const ValueKey('model-member:provider-b:model-b'),
    );
    expect(memberB, findsOneWidget);
    await tester.tap(memberB);
    await tester.pumpAndSettle();
    final actions = find.byTooltip('成员操作').last;
    await tester.ensureVisible(actions);
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('上移'));
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-editor-save');
    expect(find.byType(ModelRoutingPage), findsNothing);
    expect(repository.configuration.groups.single.members, [
      testReferenceB,
      testReferenceA,
    ]);
    expect(repository.configuration.groups.single.picked, testReferenceB);
    expect(repository.configuration.currentTarget, isNull);
    expect(repository.fetchAttempts, 0);
  });

  testWidgets('手动路由成员在列表切换不改变当前目标', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(
        withGroup: true,
        currentTarget: const DirectModelTarget(testReferenceA),
      );
    await pumpModelSettings(tester, repository);
    await tester.tap(find.text('路由'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动使用'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('route-member:route-a:provider-b:model-b')),
    );
    await tester.pumpAndSettle();
    expect(repository.configuration.groups.single.picked, testReferenceB);
    expect(
      repository.configuration.currentTarget,
      const DirectModelTarget(testReferenceA),
    );
  });

  testWidgets('管理列表标识使用中状态，删除弹窗展示名称与选用提示', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(
        withGroup: true,
        currentTarget: const DirectModelTarget(testReferenceA),
      );
    await pumpModelSettings(tester, repository);

    await tester.tap(find.text('供应商'));
    await tester.pumpAndSettle();
    expect(find.text('使用中'), findsOneWidget);

    await tester.tap(find.byTooltip('供应商操作').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('合成服务乙'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('供应商操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('先移除路由引用'), findsOneWidget);
    expect(find.text('以下路由组正引用此项，点击前往移除：'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('路由'));
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-settings-add');
    expect(find.text('尚未添加成员，点击“添加成员”选择模型。'), findsOneWidget);
    expect(find.text('0/8'), findsOneWidget);
  });
}
