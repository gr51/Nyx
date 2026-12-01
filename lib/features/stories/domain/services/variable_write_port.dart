// 声明变量写穿操作及异步持久化边界，由既有文档所有者实现校验、去重和 CAS。
import 'dart:math';

import '../models/chat_session_failure.dart';
import '../models/variable_address.dart';
import '../models/variable_snapshot.dart';
import '../models/variable_values.dart';

/// Identity restoration is for trusted persistence/transport adapters only.
/// Untrusted APIs accept addresses/values and ask VariableStore to issue IDs;
/// they must not expose opId reconstruction or bindToOwner to scripts/extensions.
/// Neither the structured ID nor its random nonce grants write authority.
final class VariableWriteOperation {
  VariableWriteOperation({
    required this.opId,
    required this.address,
    required this.values,
  }) {
    if (opId.length > maxOpIdLength) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (!_identity.hasMatch(opId)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    _checkRevision(expectedRevision);
    if (isOwnerBound) {
      _checkRevision(mirrorRevision);
    }
  }

  /// Trusted host issuance, never an identifier supplied by script/user data.
  /// vm2 binds the immutable ID to the mirror's planned CAS revision. Queued
  /// writes reserve consecutive mirror revisions before any acknowledgement.
  factory VariableWriteOperation.issue({
    required int expectedRevision,
    required VariableAddress address,
    required VariableValues values,
  }) {
    _checkRevision(expectedRevision);
    final nonce = List.generate(16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return VariableWriteOperation(opId: 'vm2-$expectedRevision-$nonce',
        address: address, values: values);
  }

  static const maxOpIdLength = 128;
  static final _random = Random.secure();
  static final _identity = RegExp(
    r'^(?:vm2-(?:0|[1-9][0-9]{0,15})|vo2-(?:0|[1-9][0-9]{0,15})-(?:0|[1-9][0-9]{0,15}))-[a-f0-9]{32}$',
  );

  final String opId;
  final VariableAddress address;
  final VariableValues values;

  /// CAS revision in the coordinate system of the receiving writer.
  int get expectedRevision => int.parse(opId.split('-')[1]);
  bool get isOwnerBound => opId.startsWith('vo2-');
  int get mirrorRevision => isOwnerBound
      ? int.parse(opId.split('-')[2]) : expectedRevision;

  /// Adapter-only translation: preserve the entire mirror identity and bind
  /// it to the selected owner's revision. Retries reuse this mapping. A
  /// different ID is a fresh command, not a retry or an authorization token.
  VariableWriteOperation bindToOwner(int ownerRevision) {
    if (isOwnerBound) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    _checkRevision(ownerRevision);
    return VariableWriteOperation(
      opId: 'vo2-$ownerRevision-$expectedRevision-${opId.split('-').last}',
      address: address, values: values,
    );
  }

  static void _checkRevision(int revision) {
    if (revision < 0 || revision >= VariableSnapshot.maxRevision) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
  }

  @override
  String toString() => 'VariableWriteOperation(<redacted>)';
}

/// The document owner atomically validates the stable address, checks the
/// revision, replaces the table, persists and remembers opId before replying.
/// Return expectedRevision + 1 after durability, or null for a conflict (also
/// for a deleted message/nonexistent swipe). Duplicate opIds must never apply
/// twice. First reject expectedRevision != operation.expectedRevision, including
/// duplicates. Once a receipt expires, its bound revision is below the owner's
/// monotonic revision, so CAS rejects it without any retired-ID collection.
/// Receipt expiry means null/reload, never blind replay. Revisions must never
/// reset or wrap for an existing document identity. Free-form/v1 IDs are rejected.
/// Other failures throw a redacted ChatSessionFailure. This is a port,
/// not a second session store; no document format is defined here.
abstract interface class VariableWritePort {
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  });
}
