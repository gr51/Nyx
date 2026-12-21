// 定义变量原文档所有者的原子事务、持久回执及会话租约边界。
import '../models/variable_snapshot.dart';
import 'variable_write_port.dart';

/// One activation only. Reopening even the same chat requires a new lease.
final class VariableWriteLease {
  VariableWriteLease({this._isCurrent});

  final bool Function()? _isCurrent;
  bool _active = true;
  bool get isActive {
    if (!_active) return false;
    try {
      return _isCurrent?.call() ?? true;
    } on Object {
      return false;
    }
  }
  void revoke() => _active = false;

  @override
  String toString() => 'VariableWriteLease(active: $_active)';
}

/// Contains only this character/chat's tables, never global or runtime tables.
/// Its revision is the original document owner's variable transaction revision.
abstract interface class VariableDocumentOwner {
  Future<VariableSnapshot> load();

  /// In ONE original-document transaction: check lease at publication, validate
  /// character/chat/message/swipe identity against live data, then check opId
  /// and canonical digest before CAS. An identical duplicate returns its saved
  /// revision even after a lost ack; a different digest or expected revision
  /// for that opId returns null. A deleted message/swipe returns null even for
  /// a duplicate. Stable swipe IDs must not be reassigned after deletion.
  /// Persist table, next revision and bounded receipt together before ack.
  /// Accept only owner-bound vo2 identities with operation.expectedRevision ==
  /// expectedRevision BEFORE receipt lookup. This is the owner CAS revision;
  /// operation.mirrorRevision is the adapter CAS revision, not the owner CAS.
  /// Keep a bounded suffix of exact receipts. After eviction the immutable ID's
  /// owner revision is stale, so CAS refuses it even if the caller substitutes
  /// the current expectedRevision. Never reset/reuse revision for this owner
  /// identity; restoring/replacing a document must fence its old activation.
  /// No writes to a sidecar/session mirror are permitted by this interface.
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required String digest,
    required VariableWriteLease lease,
  });
}
