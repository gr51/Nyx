// 验证供应商高级参数的折叠入口、请求头遮蔽与就地校验，以及请求体参数错误的延迟提示。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/presentation/pages/model_provider_page.dart';
import 'package:nyx/features/model_settings/presentation/widgets/model_editor_scaffold.dart';

import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/model_settings_fixture.dart';
import '../../../../support/pushed_page.dart';

const _value = 'synthetic-header-value';
const _body = Key('provider-extra-body');
const _headerName = Key('provider-header-name');
const _headerValue = Key('provider-header-value');

ModelProvider _provider({
  Map<String, String> headers = const {},
  Map<String, Object?> extraBody = const {},
}) => ModelProvider(
  id: 'provider-a',
  name: '合成服务',
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'test-key',
  modelIds: const ['model-a'],
  headers: headers,
  extraBody: extraBody,
);

Future<MemoryModelConnectionRepository> _open(
  WidgetTester tester, {
  ModelProvider? provider,
  bool duplicate = false,
}) async {
  final repository = MemoryModelConnectionRepository()
    ..configuration = ModelConfiguration(providers: [?provider]);
  await openPushedPage<ModelEditorResult>(
    tester,
    (_) => ModelProviderPage(
      repository: repository,
      configuration: repository.configuration,
      provider: provider,
      duplicate: duplicate,
    ),
  );
  return repository;
}

Future<void> _type(WidgetTester tester, Key field, String text) async {
  await tester.enterText(find.byKey(field), text);
  await tester.pump();
}

String? _errorOf(WidgetTester tester, Key field) =>
    tester.widget<TextField>(find.byKey(field)).decoration!.errorText;

void main() {
  testWidgets('高级参数默认折叠，添加的请求头遮蔽显示并随保存写入', (tester) async {
    final repository = await _open(tester);
    expect(find.byKey(const Key('provider-header-add')), findsNothing);
    expect(find.byKey(_body), findsNothing);
    await fillModelSettings(tester);

    await tapModelControl(tester, 'provider-advanced');
    await tapModelControl(tester, 'provider-header-add');
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('provider-header-confirm')),
          )
          .onPressed,
      isNull,
    );
    await _type(tester, _headerName, ' X-Title ');
    await _type(tester, _headerValue, ' $_value ');
    expect(tester.widget<TextField>(find.byKey(_headerValue)).obscureText, isTrue);
    await tapModelControl(tester, 'provider-header-confirm');

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('X-Title'), findsOneWidget);
    expect(find.text('1/16'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('••••••••')).semanticsLabel,
      '值已隐藏',
    );
    expect(find.textContaining(_value), findsNothing);

    await _type(tester, _body, '{"top_k": 40}');
    await tapModelControl(tester, 'model-editor-save');
    final saved = repository.configuration.providers.single;
    expect(saved.headers, {'X-Title': _value});
    expect(saved.extraBody, {'top_k': 40});
    expect(find.byType(ModelProviderPage), findsNothing);
  });

  testWidgets('被拒绝的请求头留在弹窗内就地提示，重新输入即清除，取消后不阻止保存', (tester) async {
    final repository = await _open(tester, provider: _provider());
    await tapModelControl(tester, 'provider-advanced');
    await tapModelControl(tester, 'provider-header-add');

    await _type(tester, _headerName, 'Content-Type');
    await tapModelControl(tester, 'provider-header-confirm');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_errorOf(tester, _headerName), '此请求头由应用管理。');
    expect(_errorOf(tester, _headerValue), isNull);

    await _type(tester, _headerName, 'X-Trace');
    expect(_errorOf(tester, _headerName), isNull);
    await _type(tester, _headerValue, '合成值');
    await tapModelControl(tester, 'provider-header-confirm');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_errorOf(tester, _headerName), isNull);
    expect(_errorOf(tester, _headerValue), '请求头值须为可打印 ASCII，最多 2048 个字符。');

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('0/16'), findsOneWidget);
    expect(find.text('X-Trace'), findsNothing);

    await tapModelControl(tester, 'model-editor-save');
    expect(repository.saveAttempts, 1);
    expect(repository.configuration.providers.single.headers, isEmpty);
  });

  testWidgets('已有参数时默认展开，编辑弹窗遮蔽原值，可改名与删除', (tester) async {
    final repository = await _open(
      tester,
      provider: _provider(
        headers: {'X-Key': _value, 'X-Second': ''},
        extraBody: {'top_k': 4},
      ),
    );
    expect(find.text('2/16'), findsOneWidget);
    expect(find.text('X-Key'), findsOneWidget);
    expect(find.text('未填写'), findsOneWidget);
    expect(find.textContaining(_value), findsNothing);
    expect(modelFieldText(tester, 'provider-extra-body'), '{\n  "top_k": 4\n}');

    await tester.tap(find.byKey(const ValueKey('provider-header:X-Key')));
    await tester.pumpAndSettle();
    expect(find.text('编辑请求头'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(_headerValue)).obscureText, isTrue);
    expect(modelFieldText(tester, 'provider-header-value'), _value);
    await tester.tap(find.byTooltip('显示值'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(_headerValue)).obscureText,
      isFalse,
    );
    await _type(tester, _headerName, 'X-Renamed');
    await tapModelControl(tester, 'provider-header-confirm');
    expect(find.text('X-Key'), findsNothing);
    expect(find.text('X-Renamed'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('provider-header-remove:X-Second')),
    );
    await tester.pumpAndSettle();
    expect(find.text('1/16'), findsOneWidget);
    expect(find.text('未填写'), findsNothing);

    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.providers.single.headers, {
      'X-Renamed': _value,
    });
  });

  testWidgets('复制供应商只带走请求头名称，值需重新填写', (tester) async {
    await _open(
      tester,
      provider: _provider(headers: {'X-Key': _value}),
      duplicate: true,
    );
    expect(find.text('X-Key'), findsOneWidget);
    expect(find.text('未填写'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('provider-header:X-Key')));
    await tester.pumpAndSettle();
    expect(modelFieldText(tester, 'provider-header-value'), isEmpty);
  });

  testWidgets('请求头达到上限后不再提供添加', (tester) async {
    await _open(
      tester,
      provider: _provider(
        headers: {for (var i = 0; i < ModelProvider.maxHeaders; i++) 'X-H$i': 'v'},
      ),
    );
    expect(find.text('16/16'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('provider-header-add')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('请求体参数输入中途不提示，离开字段后提示，改正即消失', (tester) async {
    await _open(tester, provider: _provider(extraBody: {'top_k': 4}));
    await _type(tester, _body, '{"top_k":');
    expect(_errorOf(tester, _body), isNull);

    await tester.tap(find.byKey(const Key('provider-name')));
    await tester.pumpAndSettle();
    expect(_errorOf(tester, _body), '填写有效的 JSON。');

    await _type(tester, _body, '{"model": "other"}');
    expect(_errorOf(tester, _body), '不能覆盖 model、messages、stream 或协议的正文和系统提示词字段。');
    await _type(tester, _body, '{"top_k": 5}');
    expect(_errorOf(tester, _body), isNull);
  });

  testWidgets('输入中途保存被拒时立即显示请求体参数错误且不写入', (tester) async {
    final repository = await _open(
      tester,
      provider: _provider(extraBody: {'top_k': 4}),
    );
    await _type(tester, _body, '[1]');
    expect(_errorOf(tester, _body), isNull);

    await tapModelControl(tester, 'model-editor-save');
    expect(repository.saveAttempts, 0);
    expect(find.byType(ModelProviderPage), findsOneWidget);
    expect(_errorOf(tester, _body), '请求体参数须为 JSON 对象。');
  });

  testWidgets('折叠后保存被拒会重新展开高级参数、显示原因并聚焦', (tester) async {
    final repository = await _open(
      tester,
      provider: _provider(extraBody: {'top_k': 4}),
    );
    await _type(tester, _body, '[1]');
    await tapModelControl(tester, 'provider-advanced');
    expect(find.byKey(_body), findsNothing);

    await tapModelControl(tester, 'model-editor-save');
    expect(repository.saveAttempts, 0);
    expect(_errorOf(tester, _body), '请求体参数须为 JSON 对象。');
    expect(
      tester.widget<TextField>(find.byKey(_body)).focusNode!.hasFocus,
      isTrue,
    );

    await _type(tester, _body, '');
    expect(_errorOf(tester, _body), isNull);
    await tapModelControl(tester, 'model-editor-save');
    expect(repository.configuration.providers.single.extraBody, isEmpty);
    expect(find.byType(ModelProviderPage), findsNothing);
  });
}
