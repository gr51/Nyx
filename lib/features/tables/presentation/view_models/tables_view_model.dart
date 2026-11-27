// 管理当前会话的表格选择、搜索、草稿审批、编辑和交换操作。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/services/opaque_id.dart';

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
});

/// 提取器生成候选操作；提交由审阅流程负责。
typedef TableExtractor = Future<TableExtractionResult?> Function(
  TableDocument snapshot,
);

final class TablesViewModel extends ChangeNotifier {
  TablesViewModel(
    this._repository, {
    required this.sessionId,
    this._extractor,
  }) {
    _changes = _repository.watchChanges(sessionId).listen((_) {
      unawaited(load());
    });
  }

  static const pageSize = 40;
  static const _codec = TableExchangeCodec();
  final TableRepository _repository;
  final TableExtractor? _extractor;
  final String sessionId;
  late final StreamSubscription<TableChangeEvent> _changes;
  final _drafts = <String, TableExtractionDraft>{};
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
  bool _extracting = false;
  bool _disposed = false;

  List<TableDocument> get tables => _tables;
  List<TableExtractionDraft> get drafts => List.unmodifiable(_drafts.values);
  bool get loading => !_loaded && _readError == null;
  bool get writing => _writing;
  bool get extracting => _extracting;
  String? get readError => _readError;
  String? get actionError => _actionError;
  bool get canExtract => _extractor != null && selectedTable != null;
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
    notifyListeners();
    try {
      final result = await extractor(snapshot);
      if (_disposed || result == null) return;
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
        ),
      );
    } on Object catch (error) {
      if (!_disposed) _actionError = _message(error, '无法提取表格数据');
    } finally {
      _extracting = false;
      if (!_disposed) notifyListeners();
    }
  }

  void enqueueDraft(TableExtractionDraft draft) {
    if (_disposed) return;
    if (draft.sessionId != sessionId || _drafts.containsKey(draft.id)) {
      throw const FormatException('草稿所属会话不匹配或 ID 重复');
    }
    _drafts[draft.id] = draft;
    notifyListeners();
  }

  void discardDraft(String draftId) {
    if (_disposed || _writing || _drafts.remove(draftId) == null) return;
    _actionError = null;
    notifyListeners();
  }

  Future<bool> approveDraft(String draftId) {
    final draft = _drafts[draftId];
    if (draft == null) return Future.value(false);
    return _write(() async {
      await _repository.applyBatch(
        sessionId,
        draft.tableId,
        draft.operations,
        expectedRevision: draft.expectedRevision,
      );
      _drafts.remove(draftId);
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
    await _repository.applyBatch(
      sessionId,
      table.tableId,
      rows.map((cells) => TableBatchOp.insertRow(cells: cells)),
      expectedRevision: table.revision,
    );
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
      await load();
      return true;
    } on Object catch (error) {
      if (!_disposed) {
        _actionError = _message(error, '无法保存表格');
        if (error is TableRepositoryException &&
            error.issue == TableRepositoryIssue.conflict) {
          await load();
        }
      }
      return false;
    } finally {
      _writing = false;
      if (!_disposed) notifyListeners();
    }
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
    super.dispose();
  }
}
