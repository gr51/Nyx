// 覆盖 JSONL 值的泛型无关比较，以及深度、节点、字符串总量和类型限制。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/st_chat_wire_value.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

Matcher _issue(ChatTransferIssue issue) => isA<ChatTransferFailure>()
    .having((failure) => failure.issue, 'issue', issue);

void main() {
  test('JSON equality ignores inferred map generics but preserves key presence', () {
    const Object empty = <dynamic, dynamic>{};
    expect(StChatWireValue.same(<String, Object?>{}, empty), isTrue);
    expect(StChatWireValue.same({'nested': <String, Object?>{}},
      <dynamic, dynamic>{'nested': <dynamic, dynamic>{}}), isTrue);
    expect(StChatWireValue.same({}, null), isFalse);
    expect(StChatWireValue.same({}, {'extra': null}), isFalse);
    expect(StChatWireValue.same({'extra': null}, {'extra': {}}), isFalse);
    expect(StChatWireValue.same({'list': [null, {}, 1]},
      <dynamic, dynamic>{'list': [null, <dynamic, dynamic>{}, 1]}), isTrue);
    expect(StChatWireValue.same([{}, 1], [1, {}]), isFalse);
  });

  test('cycles cannot overflow recursive copying', () {
    final source = <String, Object?>{};
    source['self'] = source;
    expect(() => StChatWireValue.object(source),
        throwsA(_issue(ChatTransferIssue.tooLarge)));
  });

  test('node count is bounded even with short scalar values', () {
    final source = <String, Object?>{
      'nodes': List.filled(StChatWireLimits.maxCollectionEntries, List.filled(8, 0)),
    };
    expect(() => StChatWireValue.object(source),
        throwsA(_issue(ChatTransferIssue.tooLarge)));
  });

  test('string budget includes unknown keys and values across a row', () {
    final text = 'x' * (StChatWireLimits.maxLineBytes ~/ 2);
    expect(() => StChatWireValue.object({'a': text, 'b': text}),
        throwsA(_issue(ChatTransferIssue.tooLarge)));
  });

  test('non JSON keys objects and non finite numbers are rejected', () {
    for (final value in <Object?>[
      {1: 'synthetic'}, Object(), double.nan, double.infinity,
    ]) {
      expect(() => StChatWireValue.object({'value': value}),
          throwsA(_issue(ChatTransferIssue.malformed)));
    }
  });
}
