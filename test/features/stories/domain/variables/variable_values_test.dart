// 验证变量树的深冻结、JSON 大小预算和失败分类，避免错误输入污染同步镜像。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/domain/variables/variable_write_port.dart';

Matcher _failure(ChatSessionFailureKind kind) => isA<ChatSessionFailure>()
    .having((failure) => failure.kind, 'kind', kind);

void main() {
  test('freezes source containers at every level', () {
    final child = <String, Object?>{'score': 1};
    final list = <Object?>[child];
    final source = <String, Object?>{'items': list};
    final frozen = VariableValues(source);
    child['score'] = 2;
    list.clear();
    source.clear();

    final items = frozen.entries['items']! as List<Object?>;
    expect(items, [<String, Object?>{'score': 1}]);
    expect(() => frozen.entries['other'] = true, throwsUnsupportedError);
    expect(() => items.clear(), throwsUnsupportedError);
    expect(
      () => (items.single! as Map<String, Object?>)['score'] = 3,
      throwsUnsupportedError,
    );
  });

  test('counts encoded UTF-8 JSON bytes including escapes and punctuation', () {
    final source = <String, Object?>{
      '中文': ['\n"', null, false, 12, 1.5],
      'empty': <String, Object?>{},
    };
    expect(
      VariableValues(source).byteLength,
      utf8.encode(jsonEncode(source)).length,
    );
  });

  test('byte budget is independent of the per-string limit', () {
    expect(
      () => VariableValues({'wide': '汉' * VariableValues.maxStringLength}),
      returnsNormally,
    );
    expect(
      () => VariableValues({
        'first': '汉' * VariableValues.maxStringLength,
        'second': '汉' * VariableValues.maxStringLength,
      }),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
  });

  test('bounds collection lengths, total nodes, keys and depth', () {
    expect(
      () => VariableValues({
        'list': List<Object?>.filled(VariableValues.maxCollectionLength + 1, 0),
      }),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
    expect(
      () => VariableValues({
        'tree': [
          for (var index = 0; index < 9; index++)
            List<Object?>.filled(VariableValues.maxCollectionLength, null),
        ],
      }),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
    expect(
      () => VariableValues({'k' * (VariableValues.maxKeyLength + 1): 0}),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
    Object? deep = 0;
    for (var index = 0; index <= VariableValues.maxDepth; index++) {
      deep = [deep];
    }
    expect(
      () => VariableValues({'deep': deep}),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
  });

  test('rejects cycles, foreign values, invalid keys and non-finite numbers', () {
    final cycle = <Object?>[];
    cycle.add(cycle);
    for (final value in [
      cycle,
      <int, Object?>{1: 'bad'},
      Object(),
      double.nan,
      double.infinity,
      double.negativeInfinity,
      <String, Object?>{'': 1},
    ]) {
      expect(
        () => VariableValues({'value': value}),
        throwsA(_failure(ChatSessionFailureKind.invalidRecord)),
      );
    }
  });

  test('bounds snapshot totals independently of individual table limits', () {
    final table = VariableValues({
      'first': 'x' * VariableValues.maxStringLength,
      'second': 'x' * VariableValues.maxStringLength,
    });
    expect(
      () => VariableSnapshot.fromValues(
        revision: 0,
        values: {
          for (var index = 0; index < 33; index++)
            VariableAddress.chat('chat-$index'): table,
        },
      ),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
    expect(
      () => VariableSnapshot.fromValues(
        revision: 0,
        values: {
          for (var index = 0; index <= VariableSnapshot.maxTables; index++)
            VariableAddress.chat('chat-$index'): VariableValues(const {}),
        },
      ),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
  });

  test('snapshot and addresses redact user data in diagnostics', () {
    final address = VariableAddress.chat('private-chat-id');
    final snapshot = VariableSnapshot(
      revision: 1,
      values: {address: {'secret': 'private-value'}},
    );
    expect(address.toString(), isNot(contains('private-chat-id')));
    expect(snapshot.toString(), isNot(contains('private-value')));
    expect(snapshot.values[address].toString(), contains('<redacted>'));
  });

  test('opIds are bounded and cannot carry paths or raw payload text', () {
    VariableWriteOperation operation(String id) => VariableWriteOperation(
      opId: id,
      address: VariableAddress.global(),
      values: VariableValues(const {}),
    );
    final issued = VariableWriteOperation.issue(expectedRevision: 12,
        address: VariableAddress.global(), values: VariableValues(const {}));
    expect(() => operation(issued.opId), returnsNormally);
    expect(
      () => operation('x' * (VariableWriteOperation.maxOpIdLength + 1)),
      throwsA(_failure(ChatSessionFailureKind.tooLarge)),
    );
    for (final id in ['', 'a/b', 'line\nbreak', 'two words', 'v1-12-abc_123',
      'vm2-01-${'a' * 32}', 'vm2-9007199254740991-${'a' * 32}']) {
      expect(
        () => operation(id),
        throwsA(_failure(ChatSessionFailureKind.invalidRecord)),
      );
    }
  });
}
