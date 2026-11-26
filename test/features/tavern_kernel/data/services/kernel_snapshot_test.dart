// 覆盖窄快照的字段白名单、swipe 变量隔离、不可变性与状态校验值漂移。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_snapshot.dart';

void main() {
  Map<String, Object?> message() => {
    'id': 'm1', 'role': 'assistant', 'name': 'Nyx', 'mes': 'hello',
    'hidden': false, 'swipes': ['hello', 'again'], 'swipeId': 0,
  };

  test('isolates immutable message and per-swipe variable projections', () {
    final source = message();
    final variables = <String, Object?>{
      'chat': <String, Object?>{},
      'message:m1:0': {'value': 1},
      'message:m1:1': {'value': 2},
    };
    final snapshot = KernelSnapshot(revision: 0, messages: [source], variables: variables);
    source['mes'] = 'external';
    expect(snapshot.messages.single['mes'], 'hello');
    expect(snapshot.variables['message:m1:1'], {'value': 2});
    expect(() => snapshot.messages.clear(), throwsUnsupportedError);
    expect(() => snapshot.messages.single['mes'] = 'mutation', throwsUnsupportedError);
    expect(() => snapshot.variables['chat'] = {}, throwsUnsupportedError);
  });

  test('refuses extra message fields, inconsistent swipes and orphan variables', () {
    KernelSnapshot make(Map<String, Object?> value, [Map<String, Object?> variables = const {}]) =>
      KernelSnapshot(revision: 0, messages: [value], variables: variables);
    expect(() => make({...message(), 'apiKey': 'secret'}), throwsA(isA<KernelFailure>()));
    expect(() => make({...message(), 'swipeId': 1}), throwsA(isA<KernelFailure>()));
    expect(() => make(message(), {'message:missing:0': <String, Object?>{}}),
      throwsA(isA<KernelFailure>()));
    expect(() => make(message(), {'global': <String, Object?>{}}), throwsA(isA<KernelFailure>()));
  });

  test('checksum ignores object insertion order and changes for revision or content', () {
    KernelSnapshot make(int revision, Map<String, Object?> values) => KernelSnapshot(
      revision: revision, messages: [message()], variables: {'chat': values},
    );
    final first = make(0, {'a': '酒馆😀', 'b': 1.25});
    expect(first.checksum, make(0, {'b': 1.25, 'a': '酒馆😀'}).checksum);
    expect(first.checksum, isNot(make(1, {'a': '酒馆😀', 'b': 1.25}).checksum));
    expect(first.checksum, isNot(make(0, {'a': 'changed', 'b': 1.25}).checksum));
    expect(first.toWire()['checksum'], first.checksum);
  });
}
