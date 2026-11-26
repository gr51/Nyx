// 验证宿主签发的结构化操作身份、镜像到 owner 的修订号映射和旧身份拒绝。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/domain/variables/variable_write_port.dart';

void main() {
  final address = VariableAddress.chat('chat');
  final values = VariableValues({'value': 'private'});
  final invalid = throwsA(isA<ChatSessionFailure>().having(
      (failure) => failure.kind, 'kind', ChatSessionFailureKind.invalidRecord));

  test('host issuance binds mirror CAS and deterministic owner translation', () {
    final operation = VariableWriteOperation.issue(expectedRevision: 37,
        address: address, values: values);
    final owner = operation.bindToOwner(12);
    expect(operation.isOwnerBound, isFalse);
    expect(operation.expectedRevision, 37);
    expect(operation.mirrorRevision, 37);
    expect(owner.isOwnerBound, isTrue);
    expect(owner.expectedRevision, 12);
    expect(owner.mirrorRevision, 37);
    expect(owner.opId, operation.bindToOwner(12).opId);
    expect(owner.opId.split('-').last, operation.opId.split('-').last);
    final restored = VariableWriteOperation(opId: owner.opId,
        address: address, values: values);
    expect(restored.expectedRevision, 12);
    expect(restored.mirrorRevision, 37);
    expect(() => owner.bindToOwner(13), invalid);
    expect(owner.toString(), isNot(contains('private')));
    final fresh = VariableWriteOperation.issue(expectedRevision: 37,
        address: address, values: values);
    expect(fresh.opId, isNot(operation.opId));
  });

  test('unbound and legacy IDs cannot be accepted as production operations', () {
    for (final id in ['free-form', 'v1-1-${'a' * 32}',
      'vm2-00-${'a' * 32}', 'vo2-1-00-${'a' * 32}',
      'vm2--1-${'a' * 32}', 'vm2-9007199254740991-${'a' * 32}']) {
      expect(() => VariableWriteOperation(opId: id, address: address, values: values), invalid);
    }
    for (final revision in [-1, VariableSnapshot.maxRevision]) {
      expect(() => VariableWriteOperation.issue(expectedRevision: revision,
          address: address, values: values), invalid);
    }
  });
}
