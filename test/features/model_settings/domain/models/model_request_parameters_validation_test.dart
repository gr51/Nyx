// 验证自定义请求参数的格式、大小、深度、不可变性和脱敏失败分类。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';

void main() {
  test('HTTP token、可打印 ASCII 与空凭据合法，保持顺序且不可修改', () {
    final source = {
      r"X-!#$%&'*+.^_`|~": ' ~',
      'authorization': '',
      'X-Long': List.filled(2048, 'x').join(),
      List.filled(64, 'a').join(): 'value',
    };
    final headers = ModelRequestParametersValidation.normalizeHeaders(source);
    expect(headers.keys.toList(), source.keys.toList());
    source.clear();
    expect(headers, hasLength(4));
    expect(() => headers['new'] = 'value', throwsUnsupportedError);
  });

  test('头数量边界与大小写重复有独立分类', () {
    final headers = {for (var i = 0; i < 16; i++) 'X-$i': ''};
    expect(ModelRequestParametersValidation.normalizeHeaders(headers), hasLength(16));
    expect(
      () => ModelRequestParametersValidation.normalizeHeaders({...headers, 'X-17': ''}),
      throwsA(_failure(ModelRequestParametersFailureKind.tooManyHeaders)),
    );
    expect(
      () => ModelRequestParametersValidation.normalizeHeaders({'X-Key': 'a', 'x-key': 'b'}),
      throwsA(_failure(ModelRequestParametersFailureKind.duplicateHeaderName)),
    );
  });

  test('拒绝非法头名、控制字符与超长头值', () {
    for (final name in ['', 'X Key', 'X:Key', '头', 'X\n', 'X\r\n', 'X\u0000', List.filled(65, 'a').join()]) {
      expect(
        () => ModelRequestParametersValidation.normalizeHeaders({name: 'private-value'}),
        throwsA(_failure(ModelRequestParametersFailureKind.invalidHeaderName)),
      );
    }
    for (final value in ['\t', '\r', '\n', '\u0000', '\u001f', '\u007f', '秘密', List.filled(2049, 'a').join()]) {
      expect(
        () => ModelRequestParametersValidation.normalizeHeaders({'X-Key': value}),
        throwsA(_failure(ModelRequestParametersFailureKind.invalidHeaderValue)),
      );
    }
  });

  test('受保护头忽略大小写，authorization 可以覆盖', () {
    for (final name in ['Content-Type', 'ACCEPT', 'Content-Length', 'Host', 'Transfer-Encoding', 'Connection']) {
      expect(
        () => ModelRequestParametersValidation.normalizeHeaders({name: 'private-value'}),
        throwsA(_failure(ModelRequestParametersFailureKind.protectedHeader)),
      );
    }
    expect(ModelRequestParametersValidation.normalizeHeaders({'Authorization': 'custom'}), {'Authorization': 'custom'});
  });

  test('JSON 文本错误、非对象根与受保护顶层键可以区分', () {
    for (final source in ['', '{', '{"private-body":}']) {
      expect(() => ModelRequestParametersValidation.parseExtraBody(source), throwsA(_failure(ModelRequestParametersFailureKind.invalidJson)));
    }
    for (final source in ['[]', 'null', 'true', '1', '"text"']) {
      expect(() => ModelRequestParametersValidation.parseExtraBody(source), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyNotObject)));
    }
    for (final key in ModelRequestParametersValidation.protectedExtraBodyKeys) {
      expect(() => ModelRequestParametersValidation.parseExtraBody(jsonEncode({key: null})), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyProtectedKey)));
    }
    expect(ModelRequestParametersValidation.parseExtraBody('{"nested":{"model":null}}'), {'nested': {'model': null}});
  });

  test('接受所有 JSON 类型，深复制并冻结嵌套容器', () {
    final list = <Object?>[null, true, 3, 0.25, '你好'];
    final nested = <String, Object?>{'items': list};
    final body = ModelRequestParametersValidation.normalizeExtraBody({'nested': nested});
    list.clear();
    nested.clear();
    final frozen = body['nested']! as Map<String, Object?>;
    expect(frozen['items'], [null, true, 3, 0.25, '你好']);
    expect(() => body.clear(), throwsUnsupportedError);
    expect(() => frozen.clear(), throwsUnsupportedError);
    expect(() => (frozen['items']! as List<Object?>).clear(), throwsUnsupportedError);
  });

  test('重复及转义同名 JSON 键不能覆盖先前参数，失败不回显正文', () {
    for (final source in [
      '{"temperature":0,"temperature":1}',
      r'{"nested":{"apiKey":"private-body","api\u004bey":"replacement"}}',
    ]) {
      expect(() => ModelRequestParametersValidation.parseExtraBody(source),
        throwsA(_failure(ModelRequestParametersFailureKind.invalidJson)));
    }
  });

  test('拒绝非 JSON 对象、非字符串键、非有限数字与循环引用', () {
    for (final value in [DateTime(2020), double.nan, double.infinity, double.negativeInfinity, {1: 'value'}, <int>{1}]) {
      expect(() => ModelRequestParametersValidation.normalizeExtraBody({'value': value}), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyInvalidValue)));
    }
    final cycle = <String, Object?>{};
    cycle['cycle'] = cycle;
    expect(() => ModelRequestParametersValidation.normalizeExtraBody(cycle), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooDeep)));
  });

  test('根容器计一层，第八层允许，第九层含空容器也拒绝', () {
    for (final listLeaf in [false, true]) {
      final allowed = _nested(8, listLeaf: listLeaf);
      expect(ModelRequestParametersValidation.normalizeExtraBody(allowed), allowed);
      expect(ModelRequestParametersValidation.parseExtraBody(jsonEncode(allowed)), allowed);
      final rejected = _nested(9, listLeaf: listLeaf);
      expect(() => ModelRequestParametersValidation.normalizeExtraBody(rejected), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooDeep)));
      expect(() => ModelRequestParametersValidation.parseExtraBody(jsonEncode(rejected)), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooDeep)));
    }
    expect(ModelRequestParametersValidation.parseExtraBody(r'{"text":"[\"{\\}]"}'), {'text': r'["{\}]'});
  });

  test('按编码后的 UTF8 和转义计算 8192 字节边界', () {
    for (final text in [
      List.filled(8184, 'a').join(),
      List.filled(2728, '你').join(),
      List.filled(1364, '\u0000').join(),
    ]) {
      final body = {'x': text};
      expect(utf8.encode(jsonEncode(body)), hasLength(8192));
      expect(ModelRequestParametersValidation.normalizeExtraBody(body), body);
      expect(() => ModelRequestParametersValidation.normalizeExtraBody({'x': '${text}a'}), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooLarge)));
    }
    expect(() => ModelRequestParametersValidation.normalizeExtraBody({'x': List.filled(10000, null)}), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooLarge)));
  });

  test('JSON 文本允许有界空白，超出输入上限拒绝', () {
    final whitespace = List.filled(10000, ' ').join();
    expect(ModelRequestParametersValidation.parseExtraBody('$whitespace{}'), isEmpty);
    expect(() => ModelRequestParametersValidation.parseExtraBody(List.filled(65537, ' ').join()), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooLarge)));
    expect(() => ModelRequestParametersValidation.parseExtraBody(jsonEncode({'x': List.filled(22000, '你').join()})), throwsA(_failure(ModelRequestParametersFailureKind.extraBodyTooLarge)));
  });

  test('失败文本只含分类，不回显头值或请求体', () {
    for (final kind in ModelRequestParametersFailureKind.values) {
      expect(ModelRequestParametersFailure(kind).toString(), 'ModelRequestParametersFailure(${kind.name})');
    }
  });
}

Matcher _failure(ModelRequestParametersFailureKind kind) =>
    isA<ModelRequestParametersFailure>().having((error) => error.kind, 'kind', kind);

Map<String, Object?> _nested(int depth, {required bool listLeaf}) {
  Object value = listLeaf ? <Object?>[] : <String, Object?>{};
  for (var i = 1; i < depth; i++) {
    value = <String, Object?>{'child': value};
  }
  return value as Map<String, Object?>;
}
