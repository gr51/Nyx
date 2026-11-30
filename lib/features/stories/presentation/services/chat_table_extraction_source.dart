// 绑定普通会话表格提取的来源快照、审批活检和记忆页生命周期内的失效通知。
import 'dart:async';

import 'package:nyx/features/tables/domain/models/table_approval.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/presentation/view_models/tables_view_model.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_session.dart';

typedef _ChatTableCapture = ({
  TableDocument table,
  ChatMessageRecord source,
  TableApprovalGuard guard,
  bool Function() isCurrent,
});

/// 仅供首方会话记忆页使用；写入仍交给表格审批仓库的最终 CAS。
final class ChatTableExtractionSource {
  ChatTableExtractionSource({
    required ChatSession session,
    required bool Function() isSessionCurrent,
    required bool Function() canCapture,
  }) : _session = session,
       _isSessionCurrent = isSessionCurrent,
       _canCapture = canCapture;

  final ChatSession _session;
  final bool Function() _isSessionCurrent;
  final bool Function() _canCapture;
  final _changes = StreamController<TableSourceChange>.broadcast(sync: true);
  final _observed = <_ChatTableCapture>[];
  _ChatTableCapture? _captured;
  bool _active = true;

  // 保持参数身份稳定，避免记忆页随会话通知重建时重置表格审阅状态。
  late final TableExtractor extractor = _extract;
  late final TableApprovalGuard? Function(TableDocument) captureApprovalGuard =
      _capture;
  late final Stream<TableSourceChange> sourceChanges = _changes.stream;

  TableApprovalGuard? _capture(TableDocument table) {
    _captured = null;
    if (!_active ||
        !_isSessionCurrent() ||
        !_canCapture() ||
        table.sessionId != _session.id) {
      return null;
    }
    final source = _session.messageStream.messages.reversed
        .where((message) =>
            !message.hidden &&
            message.role == ChatMessageRole.assistant &&
            message.mes.trim().isNotEmpty)
        .firstOrNull;
    if (source == null) return null;
    final candidateId = source.candidateIdAt(source.swipeId);
    if (candidateId == null) return null;

    ChatMessageRecord? readSource() {
      final stream = _session.messageStream;
      final latest = stream.messageAt(stream.indexOfId(source.id));
      return latest == null ||
              latest.hidden ||
              latest.role != ChatMessageRole.assistant
          ? null
          : latest;
    }

    TableApprovalContext readCurrent() {
      final latest = readSource();
      return (
        sessionId: _session.id,
        sessionRevision: _session.revision,
        source: latest == null ? null : (
          messageId: latest.id,
          swipeIndex: latest.swipeId,
          candidateValue: latest.mes,
        ),
      );
    }

    String? readCandidateId() {
      final latest = readSource();
      if (latest == null) return null;
      return latest.candidateIdAt(latest.swipeId);
    }

    final expected = readCurrent();
    bool current() {
      if (!_active || !_isSessionCurrent()) return false;
      final latest = readCurrent();
      return latest.sessionId == expected.sessionId &&
          latest.sessionRevision == expected.sessionRevision &&
          latest.source?.messageId == source.id &&
          latest.source?.candidateValue == source.mes &&
          readCandidateId() == candidateId;
    }
    final guard = TableApprovalGuard(
      expected: expected,
      readCurrent: readCurrent,
      isLeaseCurrent: current,
      sourceCandidateId: candidateId,
      readCurrentCandidateId: readCandidateId,
    );
    final capture = (
      table: table,
      source: source,
      guard: guard,
      isCurrent: current,
    );
    _captured = capture;
    _observed.add(capture);
    return guard;
  }

  Future<TableExtractionResult> _extract(TableDocument table) async {
    final capture = _captured;
    if (capture == null ||
        !identical(capture.table, table) ||
        !capture.isCurrent()) {
      throw StateError('来源消息或会话已变化，请重新提取');
    }
    final source = capture.source;
    final draft = const TableExtractionService().extract(
      snapshot: table,
      text: source.mes,
      sourceMessageId: source.id,
      sourceSwipeIndex: source.swipeId,
      sourceCandidateValue: source.mes,
      sourceCandidateId: capture.guard.sourceCandidateId,
      sourceSessionRevision: capture.guard.expected.sessionRevision,
    );
    if (!capture.guard.isCurrentFor(draft)) {
      throw StateError('来源消息或会话已变化，请重新提取');
    }
    return (
      operations: draft.operations,
      sourceMessageId: draft.sourceMessageId,
      sourceSwipeIndex: draft.sourceSwipeIndex,
      sourceCandidateId: draft.sourceCandidateId,
      sourceSessionRevision: draft.sourceSessionRevision,
    );
  }

  /// 由会话 owner 在通知界面前调用，含仅更新输入区的会话修订。
  void refresh() {
    if (_changes.isClosed) return;
    final invalidated = <String, int?>{};
    _observed.removeWhere((capture) {
      if (capture.isCurrent()) return false;
      final stream = _session.messageStream;
      final latest = stream.messageAt(stream.indexOfId(capture.source.id));
      int? swipe;
      if (_active &&
          _isSessionCurrent() &&
          latest != null &&
          !latest.hidden &&
          latest.role == ChatMessageRole.assistant &&
          (latest.candidateIdAt(latest.swipeId) !=
                  capture.guard.sourceCandidateId ||
              latest.mes == capture.source.mes)) {
        swipe = latest.swipeId;
      }
      // 换稿或仅会话修订变化由活检判定；编辑、删除、隐藏和退役废弃整源。
      final id = capture.source.id;
      if (!invalidated.containsKey(id) || swipe == null) {
        invalidated[id] = swipe;
      }
      return true;
    });
    for (final entry in invalidated.entries) {
      _changes.add((messageId: entry.key, activeSwipeIndex: entry.value));
    }
  }

  void dispose() {
    if (!_active) return;
    _active = false;
    refresh();
    _captured = null;
    unawaited(_changes.close());
  }
}
