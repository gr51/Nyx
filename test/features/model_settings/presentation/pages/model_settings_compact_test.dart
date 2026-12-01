// 验证精简列表与编辑文案、遮蔽密钥、退出保护以及窄屏大字键盘可达性。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_settings_page.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';

void main() {
  testWidgets('首页不显示凭据，编辑字段支持原生协议且密钥默认遮蔽', (tester) async {
    final repository = MemoryModelConnectionRepository();
    await pumpModelSettings(tester, repository);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('OpenAI 兼容'), findsNothing);
    await openNewProvider(tester);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.byKey(const Key('provider-protocol-selector')), findsOneWidget);
    for (final text in ['保存在本机', '保存仅记录', '尚未验证', '已保存', '等待保存']) {
      expect(find.textContaining(text), findsNothing);
    }
    expect(repository.fetchAttempts, 0);
    final keyField = find.byKey(const Key('connection-api-key'));
    expect(tester.widget<TextField>(keyField).obscureText, isTrue);
    await tester.tap(find.byTooltip('显示 API Key'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(keyField).obscureText, isFalse);
    await tester.tap(find.byTooltip('隐藏 API Key'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(keyField).obscureText, isTrue);
  });

  testWidgets('保存失败保留供应商草稿，重试成功静默回列表', (tester) async {
    final repository = MemoryModelConnectionRepository()..failSave = true;
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester);
    await tapModelControl(tester, 'model-editor-save');
    expect(find.text('保存失败，请重试。'), findsOneWidget);
    expect(find.byType(ModelProviderPage), findsOneWidget);
    expect(modelFieldText(tester, 'connection-api-key'), 'test-key');
    expect(find.text('manual-model'), findsOneWidget);
    repository.failSave = false;
    await tapModelControl(tester, 'model-editor-save');
    expect(find.byType(ModelProviderPage), findsNothing);
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    expect(repository.fetchAttempts, 0);
    expect(repository.saveAttempts, 2);
  });

  testWidgets('读取失败不能新建或覆盖，重读后恢复列表', (tester) async {
    final repository = MemoryModelConnectionRepository()..failLoad = true;
    await pumpModelSettings(tester, repository);
    expect(find.text('读取失败，请重试。'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    repository.failLoad = false;
    await tapModelControl(tester, 'connection-retry-load');
    expect(find.text('还没有模型'), findsOneWidget);
    expect(repository.saveAttempts, 0);
    expect(repository.fetchAttempts, 0);
  });

  testWidgets('独立编辑未保存返回明确确认，放弃只回列表', (tester) async {
    final repository = MemoryModelConnectionRepository();
    await pumpModelSettings(tester, repository);
    await openNewProvider(tester);
    await fillModelSettings(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃更改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('manual-model'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃更改'));
    await tester.pumpAndSettle();
    expect(find.byType(ModelProviderPage), findsNothing);
    expect(find.byType(ModelSettingsPage), findsOneWidget);
    expect(repository.saveAttempts, 0);
  });

  testWidgets('320dp两倍字号与键盘下目录可滚动搜索选择和关闭', (tester) async {
    final longId = 'model-${List.filled(20, 'long-name-').join()}';
    final repository = MemoryModelConnectionRepository()
      ..modelIds = [longId, 'short-model'];
    await pumpModelSettings(
      tester,
      repository,
      size: const Size(320, 640),
      textScale: 2,
    );
    await openNewProvider(tester);
    await fillModelSettings(tester, withModel: false);
    await tapModelControl(tester, 'provider-add-models');
    await tapModelControl(tester, 'model-picker-fetch');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('model-picker-search'));
    await tester.ensureVisible(search);
    await tester.enterText(search, 'short');
    await tester.pumpAndSettle();
    final choice = find.byKey(const ValueKey('catalog-model:short-model'));
    final list = find.byKey(const Key('model-picker-list'));
    await tester.drag(list, const Offset(0, -240));
    await tester.pumpAndSettle();
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tapModelControl(tester, 'model-picker-confirm');
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    expect(find.text('short-model'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tapModelControl(tester, 'provider-add-models');
    await tapModelControl(tester, 'model-picker-close');
    expect(find.byType(Dialog), findsNothing);
    expect(repository.fetchAttempts, 1);
  });

  testWidgets('320dp两倍字号路由策略和排序按钮可访问，计费提示只在备用策略显示', (tester) async {
    final repository = MemoryModelConnectionRepository()
      ..configuration = modelConfigurationFixture(withGroup: true);
    await pumpModelSettings(
      tester,
      repository,
      size: const Size(320, 640),
      textScale: 2,
    );
    await tester.tap(find.text('路由'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成路由'));
    await tester.pumpAndSettle();
    expect(find.text('含首次请求，备用请求也可能计费。'), findsNothing);
    await tester.ensureVisible(find.text('手动指定'));
    await tester.tap(find.text('手动指定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按序备用').last);
    await tester.pumpAndSettle();
    expect(find.text('含首次请求，备用请求也可能计费。'), findsOneWidget);
    final actions = find.byTooltip('成员操作').first;
    await tester.ensureVisible(actions);
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下移'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.groups.single.members, [
      testReferenceB,
      testReferenceA,
    ]);
    expect(repository.configuration.groups.single.maxAttempts, 2);
  });
}
