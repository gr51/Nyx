// 保存全局变量检查点、待回放记录和有界幂等回执，压缩不改变逻辑修订号。
import '../../domain/models/chat_session_failure.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';
import '../../domain/variables/variable_write_port.dart';
import 'variable_operation_digest.dart';

final class VariableReceipt {
  const VariableReceipt({
    required this.opId,
    required this.digest,
    required this.expectedRevision,
  });

  final String opId;
  final String digest;
  final int expectedRevision;
  int get revision => expectedRevision + 1;

  @override
  String toString() => 'VariableReceipt(<redacted>)';
}

final class GlobalVariableJournalEntry {
  const GlobalVariableJournalEntry(this.receipt, this.values);
  final VariableReceipt receipt;
  final VariableValues values;

  @override
  String toString() => 'GlobalVariableJournalEntry(<redacted>)';
}

final class GlobalVariableDocument {
  GlobalVariableDocument({
    required this.checkpointRevision,
    required this.checkpoint,
    required this.identityStartRevision,
    required List<GlobalVariableJournalEntry> journal,
    required List<VariableReceipt> receipts,
  }) : journal = List.unmodifiable(journal),
       receipts = List.unmodifiable(receipts);

  factory GlobalVariableDocument.empty() => GlobalVariableDocument(
    checkpointRevision: 0,
    checkpoint: VariableValues(const {}),
    identityStartRevision: 0,
    journal: const [],
    receipts: const [],
  );

  static const maxJournalEntries = 32;
  static const maxJournalBytes = 512 * 1024;
  static const maxReceipts = 256;

  final int checkpointRevision;
  final VariableValues checkpoint;
  /// v1 migration boundary. Earlier free-form IDs are never accepted by v2.
  final int identityStartRevision;
  final List<GlobalVariableJournalEntry> journal;
  final List<VariableReceipt> receipts;
  int get revision => checkpointRevision + journal.length;
  VariableValues get values => journal.isEmpty ? checkpoint : journal.last.values;
  VariableSnapshot get snapshot => VariableSnapshot.fromValues(
    revision: revision,
    values: {VariableAddress.global(): values},
  );
  int get valueNodes => _nodes(checkpoint.entries) +
      journal.fold<int>(0, (sum, row) => sum + _nodes(row.values.entries));

  VariableReceipt? receipt(String opId) {
    for (final receipt in receipts) {
      if (receipt.opId == opId) {
        return receipt;
      }
    }
    return null;
  }

  GlobalVariableDocument append(VariableWriteOperation operation) {
    if (operation.expectedRevision != revision ||
        operation.address.scope != VariableScope.global) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    if (revision >= VariableSnapshot.maxRevision) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final bytes = journal.fold<int>(0, (sum, row) => sum + row.values.byteLength);
    // Reserve 4096 nodes for document structure/receipts below mapper's 65536.
    final base = journal.length >= maxJournalEntries ||
            bytes + operation.values.byteLength > maxJournalBytes ||
            valueNodes + _nodes(operation.values.entries) > 61440
        ? compacted()
        : this;
    final receipt = VariableReceipt(
      opId: operation.opId,
      digest: variableOperationDigest(operation),
      expectedRevision: revision,
    );
    return GlobalVariableDocument(
      checkpointRevision: base.checkpointRevision,
      checkpoint: base.checkpoint,
      identityStartRevision: identityStartRevision,
      journal: [...base.journal, GlobalVariableJournalEntry(receipt, operation.values)],
      receipts: [
        ...receipts.skip(receipts.length >= maxReceipts ? 1 : 0),
        receipt,
      ],
    );
  }

  GlobalVariableDocument compacted() => GlobalVariableDocument(
    checkpointRevision: revision,
    checkpoint: values,
    identityStartRevision: identityStartRevision,
    journal: const [],
    receipts: receipts,
  );

  static int _nodes(Object? value) {
    if (value is Map<String, Object?>) {
      return 1 + value.values.fold<int>(0, (sum, child) => sum + _nodes(child));
    }
    if (value is List<Object?>) {
      return 1 + value.fold<int>(0, (sum, child) => sum + _nodes(child));
    }
    return 1;
  }

  @override
  String toString() => 'GlobalVariableDocument(revision: $revision, <redacted>)';
}
