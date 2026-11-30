// 将表格审批绑定到候选身份、原文、会话修订和有效授权租约。
import 'table_row.dart';

typedef TableApprovalSource = ({
  String messageId,
  int swipeIndex,
  String candidateValue,
});

typedef TableApprovalContext = ({
  String sessionId,
  int sessionRevision,
  TableApprovalSource? source,
});

/// 同步读取拥有者状态，供仓库在最终 CAS 事务内再次核对。
final class TableApprovalGuard {
  const TableApprovalGuard({
    required this.expected,
    required TableApprovalContext? Function() readCurrent,
    required bool Function() isLeaseCurrent,
    this.sourceCandidateId,
    String? Function()? readCurrentCandidateId,
  }) : _readCurrent = readCurrent,
       _isLeaseCurrent = isLeaseCurrent,
       _readCurrentCandidateId = readCurrentCandidateId;

  final TableApprovalContext expected;
  final String? sourceCandidateId;
  final TableApprovalContext? Function() _readCurrent;
  final bool Function() _isLeaseCurrent;
  final String? Function()? _readCurrentCandidateId;

  TableApprovalGuard withLease(bool Function() isCurrent) => TableApprovalGuard(
    expected: expected,
    readCurrent: _readCurrent,
    isLeaseCurrent: () => isCurrent() && _isLeaseCurrent(),
    sourceCandidateId: sourceCandidateId,
    readCurrentCandidateId: _readCurrentCandidateId,
  );

  bool isCurrentFor(TableExtractionDraft draft) {
    final candidateId = draft.sourceCandidateId;
    if (expected.sessionId != draft.sessionId ||
        expected.sessionRevision < 0 ||
        (draft.sourceSessionRevision != null &&
            draft.sourceSessionRevision != expected.sessionRevision) ||
        (candidateId != null &&
            (candidateId != sourceCandidateId ||
                _readCurrentCandidateId == null))) {
      return false;
    }
    final source = expected.source;
    if (draft.sourceMessageId == null) {
      if (source != null) return false;
    } else if (source == null ||
        source.messageId != draft.sourceMessageId ||
        (candidateId == null && source.swipeIndex != draft.sourceSwipeIndex) ||
        draft.sourceCandidateValue == null ||
        source.candidateValue != draft.sourceCandidateValue) {
      return false;
    }
    // 一份审批只授予一个来源，不能夹带未经当前租约核对的其他消息。
    for (final operation in draft.operations) {
      if (operation.sourceMessageId != null &&
          (source == null ||
              operation.sourceMessageId != source.messageId ||
              operation.sourceSwipeIndex != draft.sourceSwipeIndex)) {
        return false;
      }
    }
    try {
      if (!_isLeaseCurrent()) return false;
      final current = _readCurrent();
      if (candidateId == null) return current == expected && _isLeaseCurrent();
      return current != null &&
          current.sessionId == expected.sessionId &&
          current.sessionRevision == expected.sessionRevision &&
          current.source?.messageId == source!.messageId &&
          current.source?.candidateValue == source.candidateValue &&
          _readCurrentCandidateId!() == candidateId &&
          _isLeaseCurrent();
    } on Object {
      return false;
    }
  }
}
