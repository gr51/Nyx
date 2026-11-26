// 验证供应商参数草稿、校验阻止保存、凭据复制策略与迟到目录响应隔离。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';
import 'package:nyx/features/model_settings/presentation/view_models/model_provider_view_model.dart';

import '../../../../support/memory_model_connection_repository.dart';

void main() {
  late MemoryModelConnectionRepository repository;
  late ModelProviderViewModel model;
  late ModelProvider original;
  setUp(() {
    original = ModelProvider(
      id: 'p', name: 'P', baseUrl: 'https://example.invalid/v1', apiKey: 'private-api-key',
      modelIds: ['m'], headers: {'X-Key': 'private-header', 'X-Second': ''},
      extraBody: {'top_k': 4},
    );
    repository = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(providers: [original]);
    model = ModelProviderViewModel(repository: repository, configuration: repository.configuration, provider: original);
  });
  tearDown(() => model.dispose());

  test('加载草稿只读，增删改头保持顺序，保存保留参数', () async {
    expect(model.dirty, isFalse);
    expect(model.headers, original.headers);
    expect(model.extraBody.text, '{\n  "top_k": 4\n}');
    expect(() => model.headers.clear(), throwsUnsupportedError);
    expect(model.updateHeader(originalName: 'x-key', name: 'Authorization', value: 'custom-secret'), isTrue);
    expect(model.headers.keys.toList(), ['Authorization', 'X-Second']);
    expect(model.addHeader(name: 'X-Third', value: 'third'), isTrue);
    expect(model.removeHeader('x-second'), isTrue);
    expect(model.removeHeader('missing'), isFalse);
    expect(model.updateHeader(originalName: 'missing', name: 'X-Key', value: 'a'), isFalse);
    model.extraBody.text = '{"top_k":9,"enable_thinking":true}';
    expect(model.extraBodyErrorKind, isNull);
    expect(model.dirty, isTrue);
    final saved = await model.save();
    expect(saved, isNotNull);
    expect(saved!.providers.single.headers, {'Authorization': 'custom-secret', 'X-Third': 'third'});
    expect(saved.providers.single.extraBody, {'top_k': 9, 'enable_thinking': true});
    expect(model.dirty, isFalse);
    expect(
      model.extraBody.text,
      '{\n  "top_k": 9,\n  "enable_thinking": true\n}',
    );
    expect(original.headers['X-Key'], 'private-header');
  });

  test('空白请求体文本合法并保存为空对象', () async {
    model.extraBody.text = ' \n\t ';
    expect(model.extraBodyErrorKind, isNull);
    expect(model.dirty, isTrue);
    final saved = await model.save();
    expect(saved, isNotNull);
    expect(saved!.providers.single.extraBody, isEmpty);
    expect(model.extraBody.text, isEmpty);
    expect(model.dirty, isFalse);
  });

  test('请求体按文本判断修改状态，空对象载入为空文本', () async {
    final loadedText = model.extraBody.text;
    model.extraBody.text = '{"top_k":4}';
    expect(model.extraBodyErrorKind, isNull);
    expect(model.dirty, isTrue);
    model.extraBody.text = loadedText;
    expect(model.dirty, isFalse);
    model.extraBody.text = '{}';
    expect(await model.save(), isNotNull);
    await model.reload();
    expect(model.extraBody.text, isEmpty);
    expect(model.extraBodyErrorKind, isNull);
    expect(model.dirty, isFalse);
  });

  test('头校验错误保持上次合法值，阻止保存和目录，取消编辑可恢复', () async {
    for (final entry in <(String, String, ModelRequestParametersFailureKind)>[
      ('x-key', 'other', ModelRequestParametersFailureKind.duplicateHeaderName),
      ('Host', 'private-value', ModelRequestParametersFailureKind.protectedHeader),
      ('Bad Name', 'private-value', ModelRequestParametersFailureKind.invalidHeaderName),
      ('X-New', 'private-value\n', ModelRequestParametersFailureKind.invalidHeaderValue),
    ]) {
      expect(model.addHeader(name: entry.$1, value: entry.$2), isFalse);
      expect(model.headerErrorKind, entry.$3);
      expect(model.headerError, isNot(contains('private')));
      expect(model.headers, original.headers);
      expect(await model.save(), isNull);
      await model.fetchModels();
    }
    expect(repository.saveAttempts, 0);
    expect(repository.fetchAttempts, 0);
    expect(model.dirty, isTrue);
    expect(model.clearHeaderError(), isTrue);
    expect(model.headerError, isNull);
    expect(model.dirty, isFalse);
    expect(await model.save(), isNotNull);
  });

  test('重命名不能覆盖其他头，成功编辑清除错误并限制最多十六项', () {
    expect(model.updateHeader(originalName: 'X-Key', name: 'x-second', value: 'a'), isFalse);
    expect(model.headerErrorKind, ModelRequestParametersFailureKind.duplicateHeaderName);
    expect(model.updateHeader(originalName: 'X-Key', name: 'x-key', value: 'changed'), isTrue);
    expect(model.headerErrorKind, isNull);
    for (var i = 0; i < 14; i++) {
      expect(model.addHeader(name: 'X-Extra-$i', value: ''), isTrue);
    }
    expect(model.addHeader(name: 'X-Overflow', value: ''), isFalse);
    expect(model.headerErrorKind, ModelRequestParametersFailureKind.tooManyHeaders);
    expect(model.headers, hasLength(16));
    expect(model.removeHeader('X-Extra-0'), isTrue);
    expect(model.headerErrorKind, isNull);
  });

  test('失败编辑恢复原合法头值时清除目录提示，不改变端点版本', () async {
    final revision = model.endpointRevision;
    expect(model.updateHeader(originalName: 'X-Key', name: 'Host', value: 'invalid'), isFalse);
    await model.fetchModels();
    expect(model.catalogError, isNotNull);
    expect(repository.fetchAttempts, 0);
    expect(model.updateHeader(originalName: 'X-Key', name: 'X-Key', value: 'private-header'), isTrue);
    expect(model.headerErrorKind, isNull);
    expect(model.catalogError, isNull);
    expect(model.endpointRevision, revision);
    expect(model.dirty, isFalse);
    await model.fetchModels();
    expect(repository.fetchAttempts, 1);
    expect(repository.lastRequestedHeaders, original.headers);
  });

  test('非法 JSON 保留原始文本并阻止保存，正确文本恢复保存', () async {
    for (final entry in <(String, ModelRequestParametersFailureKind)>[
      ('{"private-body":', ModelRequestParametersFailureKind.invalidJson),
      ('[]', ModelRequestParametersFailureKind.extraBodyNotObject),
      ('{"stream":false}', ModelRequestParametersFailureKind.extraBodyProtectedKey),
    ]) {
      model.extraBody.text = entry.$1;
      expect(model.extraBody.text, entry.$1);
      expect(model.extraBodyErrorKind, entry.$2);
      expect(model.extraBodyError, isNot(contains('private-body')));
      expect(await model.save(), isNull);
    }
    expect(repository.saveAttempts, 0);
    model.extraBody.text = '{"reasoning_effort":"high"}';
    expect(model.extraBodyError, isNull);
    expect((await model.save())!.providers.single.extraBody, {'reasoning_effort': 'high'});
  });

  test('超限输入原样保留，编码大小和深度仍分别校验', () async {
    final tooLong = List.filled(65537, 'x').join();
    model.extraBody.text = tooLong;
    expect(model.extraBody.text, tooLong);
    expect(model.extraBodyErrorKind, ModelRequestParametersFailureKind.extraBodyTooLarge);
    expect(await model.save(), isNull);
    final encodedTooLarge = jsonEncode({'x': List.filled(8192, 'x').join()});
    model.extraBody.text = encodedTooLarge;
    expect(model.extraBody.text, encodedTooLarge);
    expect(model.extraBodyErrorKind, ModelRequestParametersFailureKind.extraBodyTooLarge);
    final deep = '${List.filled(9, '{"x":').join()}0${List.filled(9, '}').join()}';
    model.extraBody.text = deep;
    expect(model.extraBody.text, deep);
    expect(model.extraBodyErrorKind, ModelRequestParametersFailureKind.extraBodyTooDeep);
    model.extraBody.text = '{}';
    expect(model.extraBodyErrorKind, isNull);
    expect(await model.save(), isNotNull);
  });

  test('头改变使旧目录响应与选择失效，新请求使用新头，请求体不影响目录', () async {
    final old = Completer<List<String>>();
    repository.fetchBarrier = old.future;
    final revision = model.endpointRevision;
    final oldFetch = model.fetchModels();
    expect(repository.lastRequestedHeaders, original.headers);
    expect(model.updateHeader(originalName: 'X-Key', name: 'X-Key', value: 'new-secret'), isTrue);
    expect(model.endpointRevision, greaterThan(revision));
    expect(model.fetching, isFalse);
    final next = Completer<List<String>>();
    repository.fetchBarrier = next.future;
    final nextFetch = model.fetchModels();
    expect(repository.lastRequestedHeaders!['X-Key'], 'new-secret');
    old.complete(['stale']);
    await oldFetch;
    expect(model.fetching, isTrue);
    expect(model.hasCatalog, isFalse);
    expect(model.addModels(['stale'], expectedRevision: revision), isFalse);
    next.complete(['fresh']);
    await nextFetch;
    final currentRevision = model.endpointRevision;
    expect(model.catalog, ['fresh']);
    model.extraBody.text = '{"top_k":7}';
    expect(model.endpointRevision, currentRevision);
    expect(model.catalog, ['fresh']);
    model.extraBody.text = '{';
    expect(model.extraBodyErrorKind, ModelRequestParametersFailureKind.invalidJson);
    expect(model.endpointRevision, currentRevision);
    expect(model.hasCatalog, isTrue);
    expect(model.catalog, ['fresh']);
    await model.fetchModels();
    expect(repository.fetchAttempts, 2);
  });

  test('请求体编辑清除保存错误并通知，不影响正在获取的目录', () async {
    final response = Completer<List<String>>();
    repository.fetchBarrier = response.future;
    final pending = model.fetchModels();
    final revision = model.endpointRevision;
    model.saveError = '保存失败';
    var notifications = 0;
    model.addListener(() => notifications++);
    model.extraBody.text = '{';
    expect(model.saveError, isNull);
    expect(notifications, 1);
    expect(model.endpointRevision, revision);
    expect(model.fetching, isTrue);
    response.complete(['fresh']);
    await pending;
    expect(model.catalog, ['fresh']);
    expect(model.hasCatalog, isTrue);
  });

  test('保存失败保留草稿，重新加载还原参数和错误状态', () async {
    model.updateHeader(originalName: 'X-Key', name: 'X-Key', value: 'edited');
    model.extraBody.text = '{"top_k":8}';
    repository.failSave = true;
    expect(await model.save(), isNull);
    expect(model.dirty, isTrue);
    expect(model.saveError, isNotNull);
    expect(model.headers['X-Key'], 'edited');
    model.extraBody.text = '{';
    model.addHeader(name: 'Host', value: 'invalid');
    await model.reload();
    expect(model.headers, original.headers);
    expect(model.extraBody.text, '{\n  "top_k": 4\n}');
    expect(model.extraBodyErrorKind, isNull);
    expect(model.headerErrorKind, isNull);
    expect(model.dirty, isFalse);
  });

  test('复制保留头名和请求体，清空所有凭据且不修改来源', () async {
    final copy = ModelProviderViewModel(
      repository: repository, configuration: repository.configuration,
      provider: original, duplicate: true,
    );
    addTearDown(copy.dispose);
    expect(copy.apiKey.text, isEmpty);
    expect(copy.headers, {'X-Key': '', 'X-Second': ''});
    expect(copy.extraBody.text, model.extraBody.text);
    final saved = await copy.save();
    expect(saved!.provider(original.id), same(original));
    expect(saved.provider(copy.id)!.headers.values, everyElement(isEmpty));
    expect(saved.provider(copy.id)!.extraBody, original.extraBody);
  });

  test('保存完成不覆盖后续请求体文本或清除校验错误', () async {
    for (final nextText in ['{"top_k":9}', '{']) {
      model.extraBody.text = '{"top_k":8}';
      final barrier = Completer<void>();
      repository.saveBarrier = barrier.future;
      final pending = model.save();
      model.extraBody.text = nextText;
      barrier.complete();
      final saved = await pending;
      expect(saved, isNotNull);
      expect(saved!.providers.single.extraBody, {'top_k': 8});
      expect(model.extraBody.text, nextText);
      expect(model.dirty, isTrue);
      expect(
        model.extraBodyErrorKind,
        nextText == '{' ? ModelRequestParametersFailureKind.invalidJson : isNull,
      );
    }
  });

  test('保存期间和释放后拒绝头编辑，不产生迟到通知', () async {
    final barrier = Completer<void>();
    repository.saveBarrier = barrier.future;
    final saving = model.save();
    expect(model.saving, isTrue);
    expect(model.addHeader(name: 'X-New', value: ''), isFalse);
    expect(model.updateHeader(originalName: 'X-Key', name: 'X-Key', value: 'new'), isFalse);
    expect(model.removeHeader('X-Key'), isFalse);
    expect(model.clearHeaderError(), isFalse);
    expect(await model.save(), isNull);
    barrier.complete();
    await saving;
    final disposed = model;
    var notifications = 0;
    disposed.addListener(() => notifications++);
    disposed.dispose();
    expect(disposed.addHeader(name: 'X-New', value: ''), isFalse);
    expect(disposed.updateHeader(originalName: 'X-Key', name: 'X-Key', value: ''), isFalse);
    expect(disposed.removeHeader('X-Key'), isFalse);
    expect(disposed.clearHeaderError(), isFalse);
    expect(notifications, 0);
    model = ModelProviderViewModel(repository: repository, configuration: repository.configuration);
  });
}
