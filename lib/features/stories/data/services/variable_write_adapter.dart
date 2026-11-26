// 将会话变量镜像写入路由到全局仓库与原文档所有者，绑定租约和独立修订号。
import '../../domain/models/chat_session_failure.dart';
import '../../domain/variables/global_variable_repository.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_binding.dart';
import '../../domain/variables/variable_document_owner.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';
import '../../domain/variables/variable_write_port.dart';
import 'variable_operation_digest.dart';

/// One adapter per activation. The mirror revision is the sum of the three
/// owner's variable revisions; expectedRevision forwarded to each owner is its
/// own revision, never that sum. No session data is persisted by this adapter.
/// vm2-M-N becomes vo2-O-M-N, where M is the mirror CAS, O is the selected
/// owner's CAS, and N is the host nonce. Keep that mapping on exact/uncertain
/// retries; a reopened activation hydrates authoritative revisions instead of
/// accepting an earlier activation's mirror acknowledgement.
final class VariableWriteAdapter implements VariableBinding {
  VariableWriteAdapter._({
    required this.global,
    required this.characterOwner,
    required this.chatOwner,
    required this.characterId,
    required this.chatId,
    required this.lease,
    required this._snapshot,
    required this._globalRevision,
    required this._characterRevision,
    required this._chatRevision,
  });

  static const maxReceipts = 256;

  static Future<VariableWriteAdapter> open({
    required GlobalVariableRepository global,
    required String characterId,
    required String chatId,
    required VariableWriteLease lease,
    VariableDocumentOwner? characterOwner,
    VariableDocumentOwner? chatOwner,
  }) async {
    VariableAddress.validateId(characterId);
    VariableAddress.validateId(chatId);
    try {
      if (!lease.isActive) {
        throw const ChatSessionFailure(ChatSessionFailureKind.load);
      }
      final globalState = await global.load();
      final characterState = await characterOwner?.load() ??
          VariableSnapshot(revision: 0, values: const {});
      final chatState = await chatOwner?.load() ??
          VariableSnapshot(revision: 0, values: const {});
      final values = <VariableAddress, VariableValues>{};
      for (final entry in globalState.values.entries) {
        if (entry.key.scope != VariableScope.global) {
          throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
        }
        values[entry.key] = entry.value;
      }
      for (final entry in characterState.values.entries) {
        if (entry.key != VariableAddress.character(characterId)) {
          throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
        }
        values[entry.key] = entry.value;
      }
      for (final entry in chatState.values.entries) {
        if ((entry.key.scope != VariableScope.chat &&
             entry.key.scope != VariableScope.message) || entry.key.ownerId != chatId) {
          throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
        }
        values[entry.key] = entry.value;
      }
      if (!lease.isActive) {
        throw const ChatSessionFailure(ChatSessionFailureKind.load);
      }
      return VariableWriteAdapter._(
        global: global, characterOwner: characterOwner, chatOwner: chatOwner,
        characterId: characterId, chatId: chatId, lease: lease,
        globalRevision: globalState.revision,
        characterRevision: characterState.revision, chatRevision: chatState.revision,
        snapshot: VariableSnapshot.fromValues(
          revision: globalState.revision + characterState.revision + chatState.revision,
          values: values,
        ),
      );
    } on ChatSessionFailure {
      rethrow;
    } on Object {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
  }

  final GlobalVariableRepository global;
  final VariableDocumentOwner? characterOwner;
  final VariableDocumentOwner? chatOwner;
  final String characterId;
  final String chatId;
  @override
  final VariableWriteLease lease;
  VariableSnapshot _snapshot;
  int _globalRevision;
  int _characterRevision;
  int _chatRevision;
  Future<void> _tail = Future<void>.value();
  final _receipts = <String, _AdapterReceipt>{};
  _AdapterReceipt? _uncertain;
  String? _uncertainOpId;

  @override
  VariableSnapshot get snapshot => _snapshot;

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  }) {
    final result = _tail.then((_) => _write(expectedRevision, operation));
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<int?> _write(int expectedRevision, VariableWriteOperation operation) async {
    try {
      if (!lease.isActive || !_owns(operation.address) || operation.isOwnerBound ||
          operation.expectedRevision != expectedRevision) {
        return null;
      }
      final digest = variableOperationDigest(operation);
      final uncertain = _uncertain;
      if (uncertain != null && (_uncertainOpId != operation.opId ||
          uncertain.digest != digest || uncertain.mirrorRevision != expectedRevision)) {
        return null;
      }
      final duplicate = _receipts[operation.opId];
      if (duplicate != null && (duplicate.digest != digest ||
          duplicate.mirrorRevision != expectedRevision)) {
        return null;
      }
      if (duplicate == null && (expectedRevision != snapshot.revision ||
          expectedRevision >= VariableSnapshot.maxRevision)) {
        return null;
      }
      final ownerRevision = duplicate?.ownerRevision ?? uncertain?.ownerRevision ?? switch (operation.address.scope) {
        VariableScope.global => _globalRevision,
        VariableScope.character => _characterRevision,
        VariableScope.chat || VariableScope.message => _chatRevision,
      };
      // Preflight aggregate limits before any durable mutation.
      final next = duplicate == null ? VariableSnapshot.fromValues(
        revision: expectedRevision + 1,
        values: {...snapshot.values, operation.address: operation.values},
      ) : null;
      // Keep identity through ambiguous exceptions; only this exact operation
      // can be retried until the composition root opens a fresh binding.
      _uncertainOpId = operation.opId;
      _uncertain = _AdapterReceipt(digest, expectedRevision, ownerRevision);
      final ownerOperation = operation.bindToOwner(ownerRevision);
      final int? acknowledged;
      switch (operation.address.scope) {
        case VariableScope.global:
          acknowledged = await global.writeLeased(expectedRevision: ownerRevision,
              operation: ownerOperation, lease: lease);
        case VariableScope.character:
          acknowledged = await characterOwner?.write(expectedRevision: ownerRevision,
              operation: ownerOperation, digest: digest, lease: lease);
        case VariableScope.chat:
        case VariableScope.message:
          acknowledged = await chatOwner?.write(expectedRevision: ownerRevision,
              operation: ownerOperation, digest: digest, lease: lease);
      }
      if (!lease.isActive || acknowledged == null || acknowledged != ownerRevision + 1) {
        return null;
      }
      if (duplicate != null) {
        _uncertain = null;
        _uncertainOpId = null;
        return expectedRevision + 1;
      }
      switch (operation.address.scope) {
        case VariableScope.global:
          _globalRevision = acknowledged;
        case VariableScope.character:
          _characterRevision = acknowledged;
        case VariableScope.chat:
        case VariableScope.message:
          _chatRevision = acknowledged;
      }
      _snapshot = next!;
      if (_receipts.length == maxReceipts) {
        _receipts.remove(_receipts.keys.first);
      }
      _receipts[operation.opId] = _AdapterReceipt(digest, expectedRevision, ownerRevision);
      _uncertain = null;
      _uncertainOpId = null;
      return snapshot.revision;
    } on ChatSessionFailure {
      rethrow;
    } on Object {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  bool _owns(VariableAddress address) => switch (address.scope) {
    VariableScope.global => true,
    VariableScope.character => address.ownerId == characterId,
    VariableScope.chat || VariableScope.message => address.ownerId == chatId,
  };

  @override
  String toString() => 'VariableWriteAdapter(<redacted>)';
}

final class _AdapterReceipt {
  const _AdapterReceipt(this.digest, this.mirrorRevision, this.ownerRevision);
  final String digest;
  final int mirrorRevision;
  final int ownerRevision;
}
