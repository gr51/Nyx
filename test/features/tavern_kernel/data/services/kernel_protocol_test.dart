// 覆盖内部协议的重复键拒绝、JSON 限额、帧校验与敏感异常脱敏。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';

Matcher failure(KernelError code) => isA<KernelFailure>().having(
  (value) => value.code, 'code', code,
);

void main() {
  test('rejects nested escaped duplicate keys before JSON overwrites them', () {
    expect(() => KernelProtocol.decode(r'{"a":{"key":1,"\u006bey":2}}'),
      throwsA(failure(KernelError.invalid)));
    expect(() => KernelProtocol.decode('{"a":1,"a":2}'),
      throwsA(failure(KernelError.invalid)));
  });

  test('round trips portable JSON and refuses unsupported or unsafe values', () {
    final value = <String, Object?>{
      'unicode': '酒馆😀', 'list': [null, true, 1.25], 'zero': -0.0,
    };
    final decoded = KernelProtocol.decode(KernelProtocol.encode(value));
    expect(decoded, {...value, 'zero': 0});
    expect(() => (decoded['list'] as List).add('mutation'), throwsUnsupportedError);
    expect(() => KernelProtocol.copyJson(double.nan), throwsA(failure(KernelError.invalid)));
    expect(() => KernelProtocol.copyJson({'constructor': 'secret'}),
      throwsA(failure(KernelError.invalid)));
    expect(() => KernelProtocol.copyJson(DateTime(2026)), throwsA(failure(KernelError.invalid)));
    expect(const KernelFailure(KernelError.invalid).toString(), isNot(contains('secret')));
  });

  test('rejects oversized UTF-8, collections and nesting before dispatch', () {
    expect(() => KernelProtocol.decode(' ' * (KernelProtocol.maxBytes + 1)),
      throwsA(failure(KernelError.limit)));
    expect(() => KernelProtocol.copyJson('中' * 65537), throwsA(failure(KernelError.limit)));
    expect(() => KernelProtocol.copyJson(List.filled(2049, null)),
      throwsA(failure(KernelError.limit)));
    expect(() => KernelProtocol.copyJson(List.filled(100, 'x' * 65536)),
      throwsA(failure(KernelError.limit)));
    expect(() => KernelProtocol.decode('${'[' * 26}0${']' * 26}'),
      throwsA(failure(KernelError.limit)));
    final bytes = jsonEncode({'text': List.filled(4, '中' * 30000)});
    expect(() => KernelProtocol.decode(bytes), throwsA(failure(KernelError.limit)));
  });

  test('requests require exact ABI v1 envelope and safe frame identity', () {
    final fields = <String, Object?>{
      'abi': 1, 'frameId': 'frame1', 'id': 'rpc:1', 'method': 'state.snapshot',
      'revision': 0, 'opId': null, 'params': <String, Object?>{},
    };
    expect(KernelRequest.decode(jsonEncode(fields)).frameId, 'frame1');
    expect(() => KernelRequest.decode(jsonEncode({...fields, 'extra': true})),
      throwsA(failure(KernelError.invalid)));
    expect(() => KernelRequest.decode(jsonEncode({...fields, 'revision': -1})),
      throwsA(failure(KernelError.invalid)));
    expect(() => KernelRequest.decode(jsonEncode({...fields, 'frameId': 'https://secret'})),
      throwsA(failure(KernelError.invalid)));
  });
}
