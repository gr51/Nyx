// 验证显式目录获取、多选与手填，以及取消和迟到响应不会修改供应商草稿。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  testWidgets('进入多选器不联网，显式获取后搜索多选确认才加入草稿', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..modelIds = ['alpha-model', 'beta-model'];
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester, withModel: false);
    await tapModelControl(tester, 'provider-add-models');
    expect(repository.fetchAttempts, 0);
    await tapModelControl(tester, 'model-picker-fetch');
    expect(repository.fetchAttempts, 1);
    await tester.tap(find.byKey(const ValueKey('catalog-model:alpha-model')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('model-picker-search')),
      'beta',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('catalog-model:beta-model')));
    await tapModelControl(tester, 'model-picker-confirm');
    expect(find.text('alpha-model'), findsOneWidget);
    expect(find.text('beta-model'), findsOneWidget);
    expect(repository.saveAttempts, 0);
    await tapModelControl(tester, 'provider-add-models');
    expect(repository.fetchAttempts, 1);
    await tapModelControl(tester, 'model-picker-fetch');
    expect(repository.fetchAttempts, 2);
    await tapModelControl(tester, 'model-picker-close');
    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.providers.single.modelIds, [
      'alpha-model',
      'beta-model',
    ]);
    // 87bd9e8：首次建立可用连接时自动选中第一个模型。
    expect(
      repository.configuration.currentTarget,
      isA<DirectModelTarget>().having(
        (target) => target.reference.modelId,
        'modelId',
        'alpha-model',
      ),
    );
  });

  testWidgets('取消多选和手填不改变草稿，可无目录直接添加准确上游标识', (tester) async {
    final repository = MemoryModelConnectionRepository();
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester, withModel: false);
    await tapModelControl(tester, 'provider-add-models');
    await tester.enterText(
      find.byKey(const Key('model-picker-manual')),
      'discarded-model',
    );
    await tapModelControl(tester, 'model-picker-add-manual');
    await tapModelControl(tester, 'model-picker-close');
    expect(find.text('discarded-model'), findsNothing);
    await tapModelControl(tester, 'provider-add-models');
    await tester.enterText(
      find.byKey(const Key('model-picker-manual')),
      'group/remote-route',
    );
    await tapModelControl(tester, 'model-picker-add-manual');
    await tapModelControl(tester, 'model-picker-confirm');
    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.providers.single.modelIds, [
      'group/remote-route',
    ]);
    expect(repository.configuration.groups, isEmpty);
    expect(repository.fetchAttempts, 0);
  });

  testWidgets('取消进行中的目录后仍能保存，迟到结果不重开窗口或添加', (tester) async {
    final pending = Completer<List<String>>();
    final repository = MemoryModelConnectionRepository()
      ..fetchBarrier = pending.future;
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester);
    await tapModelControl(tester, 'provider-add-models');
    await tapModelControl(tester, 'model-picker-fetch', settle: false);
    expect(repository.fetchAttempts, 1);
    await tapModelControl(tester, 'model-picker-close');
    await tapModelControl(tester, 'model-editor-save');
    expect(find.byType(ModelProviderPage), findsNothing);
    pending.complete(['late-model']);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(repository.configuration.providers.single.modelIds, [
      'manual-model',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('目录失败可手填且刷新恢复不自动选择，已有模型不丢失', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..fetchFailure = const ModelConnectionFailure(
        ModelConnectionFailureKind.authentication,
      );
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester);
    await tapModelControl(tester, 'provider-add-models');
    await tapModelControl(tester, 'model-picker-fetch');
    expect(find.text('认证失败，检查地址和 API Key。'), findsOneWidget);
    repository.fetchFailure = null;
    await tapModelControl(tester, 'model-picker-fetch');
    await tapModelControl(tester, 'model-picker-close');
    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.providers.single.modelIds, [
      'manual-model',
    ]);
    expect(repository.fetchAttempts, 2);
  });

  testWidgets('没有地址仍可手填，显式获取才就地校验', (tester) async {
    final repository = MemoryModelConnectionRepository();
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await tapModelControl(tester, 'provider-add-models');
    expect(find.byType(Dialog), findsOneWidget);
    await tapModelControl(tester, 'model-picker-fetch');
    expect(repository.fetchAttempts, 0);
    expect(find.text('检查接口地址和 API Key 后重试。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('model-picker-manual')),
      'manual-model',
    );
    await tapModelControl(tester, 'model-picker-add-manual');
    await tapModelControl(tester, 'model-picker-confirm');
    expect(find.text('manual-model'), findsOneWidget);
  });
}
