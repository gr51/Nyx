// 管理当前会话的表格选择、搜索、草稿审批、编辑和交换操作。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/table_approval.dart';
import '../../domain/models/table_batch.dart';
import '../../domain/models/table_query.dart';
import '../../domain/models/table_row.dart';
import '../../domain/models/table_schema.dart';
import '../../domain/repositories/table_repository.dart';
import '../../domain/services/table_exchange_codec.dart';

typedef TableExtractionResult = ({
  Iterable<TableBatchOp> operations,
  String? sourceMessageId,
  int? sourceSwipeIndex,
  String? sourceCandidateId,
  int? sourceSessionRevision,
});

/// 提取器生成候选操作；提交由审阅流程负责。
typedef TableExtractor = Future<TableExtractionResult?> Function(
  TableDocument snapshot,
);

/// 候选索引为空表示消息内容被编辑或删除。
typedef TableSourceChange = ({String messageId, int? activeSwipeIndex});

final class TablesViewModel extends ChangeNotifier {
  TablesViewModel(
    this._repository, {
    required this.sessionId,
    TableExtractor? extractor,
    this.captureApprovalGuard,
    Stream<TableSourceChange>? sourceChanges,
  }) : _extractor = extractor {
    _changes = _repository.watchChanges(sessionId).listen((_) {
      if (_writing) {
        _refreshPending = true;
      } else {
        unawaited(load());
      }
    });
    _sourceChanges = sourceChanges?.listen(
      (change) => markSourceChanged(
        change.messageId,
        activeSwipeIndex: change.activeSwipeIndex,
      ),
    );
  }

  static const pageSize = 40;
  static const _codec = TableExchangeCodec();
  final TableRepository _repository;
  final TableExtractor? _extractor;
  final TableApprovalGuard? Function(TableDocument snapshot)? captureApprovalGuard;
  final String sessionId;
  late final StreamSubscription<TableChangeEvent> _changes;
  late final StreamSubscription<TableSourceChange>? _sourceChanges;
  final _drafts = <String, TableExtractionDraft>{};
  final _staleDraftIds = <String>{};
  final _sourceEdits = <String, int>{};
  final _sourceSwipes = <String, ({int tick, int swipe})>{};
  int _sourceTick = 0;
  List<TableDocument> _tables = const [];
  List<TableRowRecord> _filteredRows = const [];
  String? _selectedTableId;
  String _search = '';
  String? _readError;
  String? _actionError;
  int _readTicket = 0;
  int _page = 0;
  bool _loaded = false;
  bool _writing = false;
  bool _refreshPending = false;
  bool _extracting = false;
  bool _disposed = false;

  List<TableDocument> get tables => _tables;
  List<TableExtractionDraft> get drafts => List.unmodifiable(_drafts.values);
  bool get loading => !_loaded && _readError == null;
  bool get writing => _writing;
  bool get extracting => _extracting;
  String? get readError => _readError;
  String? get actionError => _actionError;
  bool get canExtract =>
      _extractor != null && captureApprovalGuard != null && selectedTable != null;
  bool get canUndoLastCommit {
    final table = selectedTable;
    final repository = _repository;
    return table != null &&
        repository is TableUndoRepository &&
        (repository as TableUndoRepository).canUndoCommit(
          sessionId,
          table.tableId,
          table.revision,
        );
  }

  int get filteredCount => _filteredRows.length;
  int get page => _page;
  int get pageCount => (filteredCount + pageSize - 1) ~/ pageSize;
  Iterable<TableRowRecord> get visibleRows =>
      _filteredRows.skip(_page * pageSize).take(pageSize);

  TableDocument? get selectedTable => tableFor(_selectedTableId);

  TableDocument? tableFor(String? id) {
    for (final table in _tables) {
      if (table.tableId == id) return table;
    }
    return null;
  }

  Future<void> load() async {
    if (_disposed) return;
    final ticket = ++_readTicket;
    try {
      final tables = await _repository.listTables(sessionId);
      if (_disposed || ticket != _readTicket) return;
      _readError = null;
      _loaded = true;
      _tables = List.unmodifiable(tables);
      if (selectedTable == null) {
        _selectedTableId = tables.isEmpty ? null : tables.first.tableId;
        _page = 0;
      }
      _filterRows();
    } on Object catch (error) {
      if (_disposed || ticket != _readTicket) return;
      _readError = _message(error, '无法加载表格');
    }
    notifyListeners();
  }

  void selectTable(String id) {
    if (_disposed || id == _selectedTableId || tableFor(id) == null) return;
    _selectedTableId = id;
    _actionError = null;
    _page = 0;
    _filterRows();
    notifyListeners();
  }

  void setSearch(String text) {
    if (_disposed || _search == text) return;
    _search = text;
    _page = 0;
    _filterRows();
    notifyListeners();
  }

  void setPage(int page) {
    if (_disposed || page < 0 || page >= pageCount || page == _page) return;
    _page = page;
    notifyListeners();
  }

  void _filterRows() {
    final table = selectedTable;
    _filteredRows = table == null
        ? const []
        : TableQuery(searchText: _search).apply(table);
    if (pageCount == 0) {
      _page = 0;
    } else if (_page >= pageCount) {
      _page = pageCount - 1;
    }
  }

  Future<bool> createTable(TableSchema schema) => _write(() async {
    final table = await _repository.createTable(sessionId, schema);
    if (_disposed) return;
    _selectedTableId = table.tableId;
    _page = 0;
  });

  Future<bool> insertRow(TableDocument table, Map<String, Object?> cells) =>
      _write(() async {
        _checkSession(table);
        await _repository.insertRow(
          sessionId,
          table.tableId,
          cells,
          expectedRevision: table.revision,
        );
      });

  Future<bool> editCell(
    TableDocument table,
    String rowId,
    String columnId,
    Object? value,
  ) => _write(() async {
    _checkSession(table);
    await _repository.updateCell(
      sessionId,
      table.tableId,
      rowId,
      columnId,
      value,
      expectedRevision: table.revision,
    );
  });

  Future<bool> deleteRow(TableDocument table, String rowId) => _write(() async {
    _checkSession(table);
    await _repository.deleteRow(
      sessionId,
      table.tableId,
      rowId,
      expectedRevision: table.revision,
    );
  });

  Future<void> extractSelected() async {
    final extractor = _extractor;
    final snapshot = selectedTable;
    if (_disposed || _extracting || extractor == null || snapshot == null) {
      return;
    }
    _extracting = true;
    _actionError = null;
    final sourceTick = _sourceTick;
    notifyListeners();
    try {
      final guard = captureApprovalGuard?.call(snapshot);
      if (guard == null) {
        throw const FormatException('当前会话无法核对表格来源，请重新打开后再提取');
      }
      final result = await extractor(snapshot);
      if (_disposed || result == null) return;
      if (result.sourceSessionRevision != guard.expected.sessionRevision) {
        throw const FormatException('来源会话已变化，请重新提取');
      }
      final operations = List<TableBatchOp>.of(result.operations);
      if (operations.isEmpty) return;
      enqueueDraft(
        TableExtractionDraft(
          id: newOpaqueId(),
          sessionId: sessionId,
          tableId: snapshot.tableId,
          expectedRevision: snapshot.revision,
          operations: operations,
          sourceMessageId: result.sourceMessageId,
          sourceSwipeIndex: result.sourceSwipeIndex,
          sourceCandidateValue: guard.expected.source?.candidateValue,
          sourceCandidateId: result.sourceCandidateId,
          sourceSessionRevision: result.sourceSessionRevision,
          approvalGuard: guard,
        ),
        sourceChanged: _sourceChangedSince(
          result,
          sourceTick,
          stable: result.sourceCandidateId != null,
        ),
      );
    } on Object catch (error) {
      if (!_disposed) _actionError = _message(error, '无法提取表格数据');
    } finally {
      _extracting = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool _sourceChangedSince(
    TableExtractionResult result,
    int tick, {
    required bool stable,
  }) {
    final source = result.sourceMessageId;
    if (source == null) return false;
    final selection = _sourceSwipes[source];
    return (_sourceEdits[source] ?? 0) > tick ||
        (!stable &&
            selection != null &&
            selection.tick > tick &&
            selection.swipe != result.sourceSwipeIndex);
  }

  void enqueueDraft(TableExtractionDraft draft, {bool sourceChanged = false}) {
    if (_disposed) return;
    if (draft.sessionId != sessionId || _drafts.containsKey(draft.id)) {
      throw const FormatException('草稿所属会话不匹配或 ID 重复');
    }
    final duplicate = _drafts.values.any(
      (existing) =>
          !isDraftStale(existing.id) &&
          existing.tableId == draft.tableId &&
          existing.expectedRevision == draft.expectedRevision &&
          existing.sourceMessageId == draft.sourceMessageId &&
          existing.sourceSwipeIndex == draft.sourceSwipeIndex &&
          existing.sourceCandidateValue == draft.sourceCandidateValue &&
          existing.sourceCandidateId == draft.sourceCandidateId &&
          existing.sourceSessionRevision == draft.sourceSessionRevision &&
          existing.approvalGuard?.expected == draft.approvalGuard?.expected &&
          existing.operations.length == draft.operations.length &&
          Iterable<int>.generate(draft.operations.length).every((index) {
            final a = existing.operations[index];
            final b = draft.operations[index];
            return a.kind == b.kind &&
                a.rowId == b.rowId &&
                a.sourceMessageId == b.sourceMessageId &&
                a.sourceSwipeIndex == b.sourceSwipeIndex &&
                mapEquals(a.cells, b.cells);
          }),
    );
    if (duplicate) return;
    for (final entry in _drafts.entries) {
      final existing = entry.value;
      if (!sourceChanged &&
          existing.tableId == draft.tableId &&
          existing.sourceMessageId != null &&
          existing.sourceMessageId == draft.sourceMessageId &&
          (existing.sourceCandidateId == null
              ? existing.sourceSwipeIndex != draft.sourceSwipeIndex
              : draft.sourceCandidateId != null &&
                    existing.sourceCandidateId != draft.sourceCandidateId)) {
        _staleDraftIds.add(entry.key);
      }
    }
    _drafts[draft.id] = draft;
    if (sourceChanged) _staleDraftIds.add(draft.id);
    notifyListeners();
  }

  bool isDraftStale(String draftId) {
    if (_staleDraftIds.contains(draftId)) return true;
    final draft = _drafts[draftId];
    final guard = draft?.approvalGuard;
    return draft != null && guard != null && !guard.isCurrentFor(draft);
  }

  /// 将受消息编辑或换稿影响的提取标为待复核，保留原始来源坐标。
  void markSourceChanged(String messageId, {int? activeSwipeIndex}) {
    if (_disposed) return;
    final tick = ++_sourceTick;
    if (activeSwipeIndex == null) {
      _sourceEdits[messageId] = tick;
    } else {
      _sourceSwipes[messageId] = (tick: tick, swipe: activeSwipeIndex);
    }
    var changed = false;
    for (final entry in _drafts.entries) {
      final draft = entry.value;
      if (draft.sourceMessageId != messageId) continue;
      if (activeSwipeIndex == null ||
          (draft.sourceCandidateId == null &&
              draft.sourceSwipeIndex != activeSwipeIndex)) {
        changed |= _staleDraftIds.add(entry.key);
      }
      changed |= isDraftStale(entry.key);
    }
    if (changed) notifyListeners();
  }

  void discardDraft(String draftId) {
    if (_disposed || _writing || _drafts.remove(draftId) == null) return;
    _staleDraftIds.remove(draftId);
    _actionError = null;
    notifyListeners();
  }

  Future<bool> approveDraft(String draftId) {
    final draft = _drafts[draftId];
    if (draft == null || isDraftStale(draftId)) return Future.value(false);
    return _write(() async {
      if (isDraftStale(draftId)) {
        throw const FormatException('来源已变更，请重新提取');
      }
      final repository = _repository;
      final guard = draft.approvalGuard;
      if (repository is! TableApprovalRepository || guard == null) {
        throw const FormatException('当前会话无法核对表格来源，请重新提取');
      }
      try {
        await (repository as TableApprovalRepository).approveDraft(
          draft,
          guard: guard.withLease(
            () =>
                !_disposed &&
                !isDraftStale(draftId) &&
                identical(_drafts[draftId], draft),
          ),
        );
      } on TableRepositoryException catch (error) {
        if (error.issue == TableRepositoryIssue.approvalStale) {
          _staleDraftIds.add(draftId);
        }
        rethrow;
      }
      _drafts.remove(draftId);
      _staleDraftIds.remove(draftId);
    });
  }

  Future<bool> undoLastCommit() {
    final table = selectedTable;
    final repository = _repository;
    if (table == null || repository is! TableUndoRepository) {
      return Future.value(false);
    }
    final undoRepository = repository as TableUndoRepository;
    return _write(() async {
      await undoRepository.undoLastCommit(
        sessionId,
        table.tableId,
        expectedRevision: table.revision,
      );
    });
  }

  Future<String> exportJson() async => _codec.encodeJson(
    sessionId,
    await _repository.exportAllForSession(sessionId),
  );

  String exportCsv(TableDocument table) {
    _checkSession(table);
    return _codec.encodeCsv(table);
  }

  Future<bool> importJson(String text) => _write(() async {
    await _repository.importAllForSession(sessionId, _codec.decodeJson(text));
  });

  Future<bool> importCsv(TableDocument table, String text) => _write(() async {
    _checkSession(table);
    final rows = _codec.decodeCsv(text, table.schema);
    try {
      table.schema.validateUniqueCells([
        ...table.rows.map((row) => row.cells),
        ...rows,
      ]);
    } on FormatException catch (error) {
      throw FormatException('CSV 与当前表冲突：${error.message}。可选择新建表。');
    }
    await _repository.applyBatch(
      sessionId,
      table.tableId,
      rows.map((cells) => TableBatchOp.insertRow(cells: cells)),
      expectedRevision: table.revision,
    );
  });

  Future<bool> importCsvAsNewTable(String text, String name) =>
      _write(() async {
        final document = _codec.decodeCsvAsNewTable(
          text,
          sessionId: sessionId,
          tableId: newOpaqueId(),
          name: name.trim(),
          newRowId: newOpaqueId,
          updatedAt: DateTime.now().toUtc(),
        );
        await _repository.importAllForSession(sessionId, [document]);
        if (!_disposed) {
          _selectedTableId = document.tableId;
          _page = 0;
        }
      });

  void _checkSession(TableDocument table) {
    if (table.sessionId != sessionId) {
      throw const FormatException('表不属于当前会话');
    }
  }

  Future<bool> _write(Future<void> Function() action) async {
    if (_disposed || _writing) return false;
    _writing = true;
    _actionError = null;
    notifyListeners();
    try {
      await action();
      await _refreshAfterWrite();
      return true;
    } on Object catch (error) {
      if (!_disposed) {
        _actionError = _message(error, '无法保存表格');
        if (error is TableRepositoryException &&
            error.issue == TableRepositoryIssue.conflict) {
          await _refreshAfterWrite();
        }
      }
      return false;
    } finally {
      _writing = false;
      if (!_disposed) {
        if (_refreshPending) unawaited(load());
        _refreshPending = false;
        notifyListeners();
      }
    }
  }

  Future<void> _refreshAfterWrite() async {
    do {
      _refreshPending = false;
      await load();
    } while (_refreshPending && !_disposed);
  }

  static String _message(Object error, String fallback) => switch (error) {
    TableRepositoryException(:final message) => message,
    FormatException(:final message) when error.source == null => message,
    FormatException() => '表格数据格式无效',
    _ => fallback,
  };

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes.cancel());
    unawaited(_sourceChanges?.cancel());
    super.dispose();
  }
}
