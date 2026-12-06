// 承接插件表格的仓库订阅、来源审批和展示流程，通过宿主回调核对会话租约。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/table_approval.dart';
import '../../domain/models/table_batch.dart';
import '../../domain/models/table_query.dart';
import '../../domain/models/table_row.dart';
import '../../domain/repositories/table_repository.dart';
import '../../domain/services/table_extraction_service.dart';
import '../pages/tables_page.dart';
import '../widgets/table_plugin_draft_review.dart';

/// 展示与撤销由会话宿主负责，表格功能只提供原生路由内容。
typedef TablePluginPresenter = Future<T?> Function<T>(Route<T> route);

typedef TablePluginSessionSnapshot = ({
  String sessionId,
  int revision,
  Iterable<TablePluginMessageSnapshot> messages,
});

/// 消息只投影审批所需数据，不持有聊天模型或展示层状态。
final class TablePluginMessageSnapshot {
  TablePluginMessageSnapshot({
    required this.selected,
    required this.role,
    required this.hidden,
    required Iterable<String> candidates,
    required Iterable<String> candidateIds,
  }) : candidates = List.unmodifiable(candidates),
       candidateIds = List.unmodifiable(candidateIds);

  final TableApprovalSource selected;
  final String role;
  final bool hidden;
  final List<String> candidates;
  final List<String> candidateIds;

  String? candidateIdAt(int index) =>
      index < 0 || index >= candidateIds.length ? null : candidateIds[index];

  TableApprovalSource? sourceFor(String? candidateId) {
    final index = candidateId == null
        ? selected.swipeIndex
        : candidateIds.indexOf(candidateId);
    if (index < 0) return null;
    return (
      messageId: selected.messageId,
      swipeIndex: index,
      candidateValue: candidates[index],
    );
  }
}

/// 所有回调都绑定捕获时的同一会话；设置令牌和插件租约仍由宿主核对。
final class TablePluginSession {
  const TablePluginSession({
    required this.readSnapshot,
    required this.canManage,
    required this.captureLease,
  });

  final TablePluginSessionSnapshot Function() readSnapshot;
  final bool Function() canManage;
  final bool Function()? Function() captureLease;
}

/// 每次调用携带当前插件的校验与呈现入口，服务不识别插件或聊天运行时。
final class TablePluginContext {
  const TablePluginContext({
    required this.checkCurrent,
    required this.require,
    required this.captureSession,
    required this.context,
    required this.present,
  });

  final VoidCallback checkCurrent;
  final void Function(String permission) require;
  final TablePluginSession Function() captureSession;
  final BuildContext Function() context;
  final TablePluginPresenter present;
}

final class TablePluginService {
  TablePluginService({
    required this.sessionId,
    required TableRepository? Function() repository,
    required this._isCurrent,
    required this._onChanged,
  }) : _readRepository = repository;

  final String sessionId;
  final TableRepository? Function() _readRepository;
  final bool Function() _isCurrent;
  final ValueChanged<Map<String, Object?>> _onChanged;
  StreamSubscription<TableChangeEvent>? _changes;
  TableRepository? _repository;
  bool _reviewing = false;

  TableRepository _repositoryFor(TablePluginContext request) {
    request.checkCurrent();
    if (_repository case final repository?) return repository;
    final repository = _readRepository();
    if (repository == null) throw UnsupportedError('宿主未提供表格仓库');
    _repository = repository;
    _changes = repository
        .watchChanges(sessionId)
        .listen(
          (event) {
            if (!_isCurrent()) return;
            _onChanged({
              'tableId': event.tableId,
              'revision': event.revision,
              'kind': event.kind.name,
              'affectedRowIds': event.affectedRowIds,
            });
          },
          onError: (Object _) {
            // 后续操作仍由仓库返回可处理的读取或写入错误。
          },
        );
    return repository;
  }

  Future<TableDocument?> snapshot(
    TablePluginContext request,
    String table,
  ) async {
    final snapshot = await _repositoryFor(request).getTable(sessionId, table);
    request.checkCurrent();
    return snapshot;
  }

  Future<List<Map<String, Object?>>> read(
    TablePluginContext request,
    String table,
  ) async => List.unmodifiable(
    (await snapshot(request, table))?.rows.map((row) => row.cells) ??
        const <Map<String, Object?>>[],
  );

  Future<void> replace(
    TablePluginContext request,
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    final current = await snapshot(request, table);
    if (current == null) throw StateError('目标表不存在');
    final operations = <TableBatchOp>[
      for (final row in current.rows) TableBatchOp.deleteRow(rowId: row.rowId),
      for (final cells in rows)
        TableBatchOp.insertRow(rowId: newOpaqueId(), cells: cells),
    ];
    if (operations.isEmpty) return;
    await review(
      request,
      TableExtractionDraft(
        id: newOpaqueId(),
        sessionId: sessionId,
        tableId: table,
        expectedRevision: current.revision,
        operations: operations,
      ),
    );
  }

  TablePluginMessageSnapshot? _message(
    TablePluginSessionSnapshot snapshot,
    String messageId,
  ) => snapshot.messages
      .where((message) => message.selected.messageId == messageId)
      .firstOrNull;

  TableApprovalContext _readContext(
    TablePluginSession session,
    String? sourceId, {
    String? candidateId,
  }) {
    final snapshot = session.readSnapshot();
    final message = sourceId == null ? null : _message(snapshot, sourceId);
    return (
      sessionId: snapshot.sessionId,
      sessionRevision: snapshot.revision,
      source: message == null || message.hidden
          ? null
          : message.sourceFor(candidateId),
    );
  }

  String? _readCandidateId(
    TablePluginSession session,
    TableApprovalSource source,
  ) {
    final message = _message(session.readSnapshot(), source.messageId);
    return message == null || message.hidden
        ? null
        : message.candidateIdAt(source.swipeIndex);
  }

  Future<void> open(TablePluginContext request) async {
    request.require('tables.read');
    final repository = _repositoryFor(request);
    final session = request.captureSession();
    var open = true;
    ({
      TableDocument table,
      TableApprovalSource source,
      TableApprovalGuard guard,
    })?
    captured;

    TableApprovalGuard? captureSource(TableDocument table) {
      request.checkCurrent();
      final lease = session.captureLease();
      if (lease == null ||
          !session.canManage() ||
          table.sessionId != sessionId) {
        return null;
      }
      final message = session
          .readSnapshot()
          .messages
          .where(
            (message) =>
                !message.hidden &&
                message.role == 'assistant' &&
                message.selected.candidateValue.trim().isNotEmpty,
          )
          .lastOrNull;
      if (message == null) return null;
      final source = message.selected;
      TableApprovalContext readCurrent() =>
          _readContext(session, source.messageId);
      final guard = TableApprovalGuard(
        expected: readCurrent(),
        readCurrent: readCurrent,
        isLeaseCurrent: () => open && lease(),
        sourceCandidateId: message.candidateIdAt(source.swipeIndex),
        readCurrentCandidateId: () {
          final latest = _message(session.readSnapshot(), source.messageId);
          return latest == null || latest.hidden
              ? null
              : latest.candidateIdAt(latest.selected.swipeIndex);
        },
      );
      captured = (table: table, source: source, guard: guard);
      return guard;
    }

    try {
      await request.present<void>(
        MaterialPageRoute<void>(
          builder: (_) => TablesPage(
            repository: repository,
            sessionId: sessionId,
            captureApprovalGuard: captureSource,
            extractor: (table) async {
              request.require('tables.write');
              request.require('chat.read');
              final current = captured;
              if (current == null || !identical(current.table, table)) {
                throw StateError('提取来源已变化，请重新提取');
              }
              final source = current.source;
              final draft = const TableExtractionService().extract(
                snapshot: table,
                text: source.candidateValue,
                sourceMessageId: source.messageId,
                sourceSwipeIndex: source.swipeIndex,
                sourceCandidateValue: source.candidateValue,
                sourceCandidateId: current.guard.sourceCandidateId,
                sourceSessionRevision: current.guard.expected.sessionRevision,
              );
              if (!current.guard.isCurrentFor(draft)) {
                throw StateError('来源消息或会话已变化，请重新提取');
              }
              return (
                operations: draft.operations,
                sourceMessageId: draft.sourceMessageId,
                sourceSwipeIndex: draft.sourceSwipeIndex,
                sourceCandidateId: draft.sourceCandidateId,
                sourceSessionRevision: draft.sourceSessionRevision,
              );
            },
          ),
        ),
      );
    } finally {
      open = false;
      captured = null;
    }
  }

  Future<TableDocument?> review(
    TablePluginContext request,
    TableExtractionDraft draft,
  ) async {
    request.require('tables.write');
    if (draft.sessionId != sessionId) throw StateError('表格草稿不属于当前会话');
    if (_reviewing) throw StateError('请先完成当前表格审阅');
    final repository = _repositoryFor(request);
    if (repository is! TableApprovalRepository) {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '当前表格存储无法审批草稿',
      );
    }
    final session = request.captureSession();
    final lease = session.captureLease()!;
    final sourceId = draft.sourceMessageId;
    final candidateId = draft.sourceCandidateId;
    TableApprovalContext readCurrent() =>
        _readContext(session, sourceId, candidateId: candidateId);
    final expected = readCurrent();
    final guard = TableApprovalGuard(
      expected: expected,
      readCurrent: readCurrent,
      isLeaseCurrent: () => _reviewing && lease(),
      sourceCandidateId: candidateId,
      readCurrentCandidateId: () {
        final source = readCurrent().source;
        return source == null ? null : _readCandidateId(session, source);
      },
    );
    const stale = TableRepositoryException(
      TableRepositoryIssue.approvalStale,
      '来源消息或会话已变化，请重新提取',
    );
    _reviewing = true;
    try {
      // 固定行 ID 和来源原文，预览与提交使用同一份草稿。
      draft = TableExtractionDraft(
        id: draft.id,
        sessionId: draft.sessionId,
        tableId: draft.tableId,
        expectedRevision: draft.expectedRevision,
        sourceMessageId: draft.sourceMessageId,
        sourceSwipeIndex: draft.sourceSwipeIndex,
        sourceCandidateId: draft.sourceCandidateId,
        sourceSessionRevision: draft.sourceSessionRevision,
        sourceCandidateValue: draft.sourceCandidateValue,
        operations: draft.operations.map(
          (op) => op.kind == TableBatchOpKind.insertRow && op.rowId == null
              ? TableBatchOp.insertRow(
                  rowId: newOpaqueId(),
                  cells: op.cells,
                  sourceMessageId: op.sourceMessageId,
                  sourceSwipeIndex: op.sourceSwipeIndex,
                )
              : op,
        ),
      );
      if (!guard.isCurrentFor(draft)) throw stale;
      final current = await snapshot(request, draft.tableId);
      if (current == null) throw StateError('目标表不存在');
      if (!guard.isCurrentFor(draft)) throw stale;
      const TableExtractionService().preview(current, draft);
      late final DialogRoute<TableDocument> route;
      final approval = guard.withLease(() => route.isActive);
      route = DialogRoute<TableDocument>(
        context: request.context(),
        barrierDismissible: false,
        builder: (_) => TablePluginDraftReview(
          snapshot: current,
          draft: draft,
          submit: () => (repository as TableApprovalRepository).approveDraft(
            draft,
            guard: approval,
          ),
        ),
      );
      return await request.present<TableDocument>(route);
    } finally {
      _reviewing = false;
    }
  }

  void dispose() {
    unawaited(_changes?.cancel());
  }
}
