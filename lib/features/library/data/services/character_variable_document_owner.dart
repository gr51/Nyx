// 将角色变量事务提交给角色仓库原有写队列，校验租约、角色身份、摘要和持久回执。
import 'dart:typed_data';

import '../../../stories/data/services/variable_operation_digest.dart';
import '../../../stories/domain/models/chat_session_failure.dart';
import '../../../stories/domain/models/variable_address.dart';
import '../../../stories/domain/services/variable_document_owner.dart';
import '../../../stories/domain/models/variable_snapshot.dart';
import '../../../stories/domain/services/variable_write_port.dart';
import 'character_variable_document.dart';

/// The repository owns availability checks, the per-character queue and atomic
/// publication. A null source means that this character is missing or removed.
typedef CommitCharacterVariableDocument = Future<bool> Function(
  Uint8List expected,
  Uint8List next,
  bool Function() canCommit,
);
typedef CharacterVariableAction<T> = Future<T> Function(
  Uint8List? source,
  CommitCharacterVariableDocument commit,
);
typedef CharacterVariableTransaction = Future<T> Function<T>(
  CharacterVariableAction<T> action,
);

final class CharacterVariableDocumentOwner implements VariableDocumentOwner {
  CharacterVariableDocumentOwner({
    required this.characterId,
    required this._transaction,
    this.cachedLoad,
  }) {
    VariableAddress.validateId(characterId);
  }

  final String characterId;
  final CharacterVariableTransaction _transaction;
  final Future<({String generation, VariableSnapshot snapshot})?> Function()?
  cachedLoad;
  String? _generation;
  bool _loaded = false;

  @override
  Future<VariableSnapshot> load() async {
    try {
      final fast = cachedLoad;
      if (fast != null) {
        final hit = await fast();
        if (hit != null) {
          if (_loaded && hit.generation != _generation) {
            throw const ChatSessionFailure(ChatSessionFailureKind.load);
          }
          _generation = hit.generation;
          _loaded = true;
          return hit.snapshot;
        }
      }
      return await _transaction((source, _) async {
        if (source == null) {
          throw const ChatSessionFailure(ChatSessionFailureKind.load);
        }
        final document = CharacterVariableDocument.decode(source, characterId);
        if (_loaded && document.generation != _generation) {
          throw const ChatSessionFailure(ChatSessionFailureKind.load);
        }
        _generation = document.generation;
        _loaded = true;
        return document.snapshot;
      });
    } on ChatSessionFailure {
      rethrow;
    } on Object {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
  }

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required String digest,
    required VariableWriteLease lease,
  }) async {
    if (!_loaded || !lease.isActive || !operation.isOwnerBound ||
        operation.expectedRevision != expectedRevision ||
        operation.address != VariableAddress.character(characterId) ||
        variableOperationDigest(operation) != digest) {
      return null;
    }
    try {
      return await _transaction((source, commit) async {
        if (source == null || !lease.isActive) return null;
        final document = CharacterVariableDocument.decode(source, characterId);
        // Removal/reimport fences the previous owner even if the caller failed
        // to deactivate its lease. Check before looking up old acknowledgements.
        if (document.generation != _generation) return null;
        final duplicate = document.receipt(operation.opId);
        if (duplicate != null) {
          return duplicate.digest == digest &&
                  duplicate.expectedRevision == expectedRevision && lease.isActive
              ? duplicate.revision : null;
        }
        if (document.revision != expectedRevision ||
            expectedRevision >= VariableSnapshot.maxRevision) {
          return null;
        }
        final next = document.append(operation);
        final published = await commit(source, next, () => lease.isActive);
        return published ? expectedRevision + 1 : null;
      });
    } on ChatSessionFailure {
      rethrow;
    } on Object {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  @override
  String toString() => 'CharacterVariableDocumentOwner(<redacted>)';
}
