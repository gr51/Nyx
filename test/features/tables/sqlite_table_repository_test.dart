// 验证会话表格的 SQLite 提交、查询、交换与备份恢复。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/data/services/table_backup_participant.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/services/table_exchange_codec.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/domain/services/table_prompt_formatter.dart';

import 'in_memory_sqlite_document_store.dart';

const _session = 'session-one';
const _otherSession = 'session-two';
const _table = 'items';
const _namespace = SqliteTableRepository.namespace;
const _codec = TableExchangeCodec();
const _extractor = TableExtractionService();
const _columns = [
  TableColumn(id: 'key', name: '编号', type: TableColumnType.text),
  TableColumn(
    id: 'label',
    name: '名称',
    type: TableColumnType.text,
    required: true,
  ),
  TableColumn(
    id: 'alias',
    name: '别名',
    type: TableColumnType.text,
    unique: true,
  ),
  TableColumn(id: 'score', name: '分数', type: TableColumnType.number),
  TableColumn(
    id: 'active',
    name: '启用',
    type: TableColumnType.boolean,
    defaultValue: true,
  ),
];

TableSchema _schema({
  String id = _table,
  String name = '物品',
  List<TableColumn> columns = _columns,
  String? primaryKey = 'key',
  TableInjectionPosition position = TableInjectionPosition.system,
  int depth = 0,
  int order = 100,
  int budget = 4096,
  bool enabled = true,
  String template = '{{tableName}}\n{{rows}}',
}) => TableSchema(
  id: id,
  name: name,
  columns: columns,
  primaryKeyColumn: primaryKey,
  promptTemplate: template,
  injectionPosition: position,
  injectionDepth: depth,
  injectionOrder: order,
  tokenBudget: budget,
  enabled: enabled,
);

Map<String, Object?> _cells(String key, String label) => {
  'key': key,
  'label': label,
};

Matcher _hasIssue(TableRepositoryIssue issue) => isA<TableRepositoryException>()
    .having((error) => error.issue, 'issue', issue);

Matcher _formatError(String message) => isA<FormatException>().having(
  (error) => error.message,
  'message',
  contains(message),
);

Iterable<String> _rowIds(Iterable<TableRowRecord> rows) =>
    rows.map((row) => row.rowId);

Object _storedRecord(SqliteRecord record) => (
  key: record.key,
  revision: record.revision,
  updatedAt: record.updatedAt,
  document: jsonEncode(record.document),
);

List<Object> _change(TableChangeEvent event) => [
  event.sessionId,
  event.tableId,
  event.kind,
  event.revision,
  event.affectedRowIds,
];

void main() {
  late DateTime clock;
  late InMemorySqliteDocumentStore store;
  late SqliteTableRepository repository;

  Future<TableDocument> readTable() async =>
      (await repository.getTable(_session, _table))!;

  Future<List<Object>> storedTables() async =>
      (await store.readNamespace(_namespace)).map(_storedRecord).toList();

  setUp(() {
    clock = DateTime.utc(2026, 11, 27, 8);
    var rowId = 0;
    store = InMemorySqliteDocumentStore(now: () => clock);
    repository = SqliteTableRepository(
      store: store,
      now: () => clock,
      newRowId: () => 'generated-${++rowId}',
    );
    addTearDown(() async {
      await repository.dispose();
      await store.close();
    });
  });

  group('表结构与行操作', () {
    final invalidSchemas = <String, ({TableSchema schema, String error})>{
      '空表 ID': (schema: _schema(id: ' '), error: '表 ID'),
      '空表名': (schema: _schema(name: ' '), error: '表名'),
      '没有列': (schema: _schema(columns: []), error: '1 至 64 列'),
      '列 ID 重复': (
        schema: _schema(columns: [_columns.first, ..._columns]),
        error: '列 ID 重复',
      ),
      '主键列不存在': (schema: _schema(primaryKey: 'missing'), error: '主键列不存在'),
      '默认值类型错误': (
        schema: _schema(
          columns: [
            const TableColumn(
              id: 'key',
              name: '编号',
              type: TableColumnType.number,
              defaultValue: 'not a number',
            ),
          ],
        ),
        error: '与列类型不符',
      ),
      '负深度': (schema: _schema(depth: -1), error: '深度'),
      '预算超过上限': (schema: _schema(budget: 1024 * 1024 + 1), error: '预算'),
    };
    for (final MapEntry(key: name, value: sample) in invalidSchemas.entries) {
      test('拒绝无效结构：$name，且不尝试写入', () async {
        await expectLater(
          repository.createTable(_session, sample.schema),
          throwsA(_formatError(sample.error)),
        );
        expect(store.writeAttempts, 0);
        expect(await repository.listTables(_session), isEmpty);
      });
    }

    test('创建的表可重新读取；重复 ID 冲突仅限当前会话', () async {
      expect(await repository.getTable(_session, _table), isNull);
      final created = await repository.createTable(_session, _schema());
      expect(
        (created.sessionId, created.tableId, created.revision),
        (_session, _table, 1),
      );
      expect(created.rows, isEmpty);
      await expectLater(
        repository.createTable(_session, _schema(name: '不会覆盖')),
        throwsA(_hasIssue(TableRepositoryIssue.conflict)),
      );
      await repository.createTable(_session, _schema(id: 'notes'));
      await repository.createTable(_otherSession, _schema(name: '另一会话的物品'));

      final reopened = SqliteTableRepository(store: store);
      addTearDown(reopened.dispose);
      final tables = await reopened.listTables(_session);
      expect(tables.map((table) => table.tableId), [_table, 'notes']);
      expect(tables.first.schema.name, '物品');
      expect(tables.first.schema.primaryKeyColumn, 'key');
      expect(tables.first.schema.columns.last.defaultValue, isTrue);
      expect(
        (await reopened.listTables(_otherSession)).single.schema.name,
        '另一会话的物品',
      );
      expect(store.writeAttempts, 3);
    });

    test('增删改查保留行标识和来源，区分默认值、显式 null 与空文本', () async {
      await repository.createTable(_session, _schema());
      final inserted = await repository.insertRow(
        _session,
        _table,
        _cells('A', '旧名称'),
        expectedRevision: 1,
        sourceMessageId: 'message-a',
        sourceSwipeIndex: 2,
      );
      final id = inserted.rows.single.rowId;
      expect(id, 'generated-1');
      expect(inserted.revision, 2);
      expect((await readTable()).rows.single.cells, {
        'key': 'A',
        'label': '旧名称',
        'alias': null,
        'score': null,
        'active': true,
      });
      expect((await readTable()).rows.single.updatedAt, clock);

      clock = clock.add(const Duration(seconds: 1));
      await repository.updateCell(
        _session,
        _table,
        id,
        'label',
        '新名称',
        expectedRevision: 2,
      );
      final updated = await readTable();
      expect(updated.revision, 3);
      expect(updated.rows.single.cells['label'], '新名称');
      expect(updated.rows.single.updatedAt, clock);

      await repository.updateRow(_session, _table, id, {
        'score': 2.5,
        'alias': '',
        'active': null,
      }, expectedRevision: 3);
      final patched = await readTable();
      final row = patched.rows.single;
      expect(patched.revision, 4);
      expect(row.cells, {
        'key': 'A',
        'label': '新名称',
        'alias': '',
        'score': 2.5,
        'active': null,
      });
      expect(
        (row.rowId, row.sourceMessageId, row.sourceSwipeIndex),
        (id, 'message-a', 2),
      );
      expect(
        (await repository.queryRows(
          _session,
          _table,
          TableQuery(),
        )).single.rowId,
        id,
      );

      await repository.deleteRow(_session, _table, id, expectedRevision: 4);
      final deleted = await readTable();
      expect(deleted.rows, isEmpty);
      expect(deleted.revision, 5);
      await expectLater(
        repository.deleteRow(_session, _table, id, expectedRevision: 5),
        throwsA(_hasIssue(TableRepositoryIssue.notFound)),
      );
      expect(store.writeAttempts, 5);
    });

    test('查询先组合筛选，再稳定排序和分页；空值始终在最后', () async {
      await repository.createTable(_session, _schema());
      await repository.applyBatch(_session, _table, [
        for (final (id, name, score, active) in [
          ('z', 'Iron Gate', 20, true),
          ('a', 'IRON KEY', 20, true),
          ('b', 'iron ring', 9, true),
          ('n', 'iron nail', null, true),
          ('x', 'iron ore', 99, false),
          ('y', 'Copper', 100, true),
        ])
          TableBatchOp.insertRow(
            rowId: id,
            cells: {..._cells(id, name), 'score': score, 'active': active},
          ),
        TableBatchOp.insertRow(
          rowId: 'alias',
          cells: {..._cells('alias', 'iron lock'), 'alias': 'tag', 'score': 18},
        ),
      ], expectedRevision: 1);

      Future<Iterable<String>> ids(TableQuery query) async =>
          _rowIds(await repository.queryRows(_session, _table, query));

      TableQuery filtered({
        bool descending = false,
        int offset = 0,
        int? limit,
      }) => TableQuery(
        whereEquals: const {'active': true, 'alias': null},
        searchText: ' iRoN ',
        sortByColumn: 'score',
        descending: descending,
        offset: offset,
        limit: limit,
      );

      expect(await ids(filtered()), ['b', 'a', 'z', 'n']);
      expect(await ids(filtered(descending: true)), ['a', 'z', 'b', 'n']);
      expect(await ids(filtered(descending: true, offset: 1, limit: 2)), [
        'z',
        'b',
      ]);
      expect(await ids(filtered(offset: 4)), isEmpty);
      expect(await ids(filtered(limit: 0)), isEmpty);
      expect(await ids(TableQuery(whereEquals: const {'score': null})), ['n']);
      for (final query in [
        TableQuery(offset: -1),
        TableQuery(limit: -1),
        TableQuery(sortByColumn: 'missing'),
        TableQuery(whereEquals: const {'missing': null}),
        TableQuery(whereEquals: const {'score': '20'}),
      ]) {
        await expectLater(ids(query), throwsFormatException);
      }
      await expectLater(
        repository.queryRows(_otherSession, _table, TableQuery()),
        throwsA(_hasIssue(TableRepositoryIssue.notFound)),
      );
    });
  });

  group('CAS、批量事务与变更订阅', () {
    test('单次写入与批量事务均拒绝过期修订，不触及存储', () async {
      await repository.createTable(_session, _schema());
      await repository.insertRow(
        _session,
        _table,
        _cells('A', '已提交'),
        rowId: 'existing',
        expectedRevision: 1,
      );
      final before = await storedTables();
      final events = <TableChangeEvent>[];
      final subscription = repository.watchChanges(_session).listen(events.add);
      addTearDown(subscription.cancel);
      final conflict = throwsA(_hasIssue(TableRepositoryIssue.conflict));

      await expectLater(
        repository.updateCell(
          _session,
          _table,
          'existing',
          'label',
          '过期单写',
          expectedRevision: 1,
        ),
        conflict,
      );
      await expectLater(
        repository.applyBatch(_session, _table, [
          const TableBatchOp.deleteRow(rowId: 'existing'),
          TableBatchOp.insertRow(rowId: 'late', cells: _cells('B', '过期批量')),
        ], expectedRevision: 1),
        conflict,
      );
      await Future<void>.delayed(Duration.zero);
      expect(await storedTables(), before);
      expect(store.writeAttempts, 2);
      expect((await readTable()).revision, 2);
      expect(events, isEmpty);
    });

    final invalidRows = <String, ({Map<String, Object?> cells, String error})>{
      '主键重复': (cells: _cells('A', '重复键'), error: '编号”的值必须唯一'),
      '唯一列重复': (
        cells: {..._cells('B', '重复别名'), 'alias': 'occupied'},
        error: '别名”的值必须唯一',
      ),
      '必填值为空': (cells: _cells('B', '  '), error: '名称”不能为空'),
      '类型错误': (
        cells: {..._cells('B', '错误分数'), 'score': '5'},
        error: '分数”的值与列类型不符',
      ),
    };
    for (final MapEntry(key: name, value: sample) in invalidRows.entries) {
      test('批量第 2 条$name，回滚第 1 条且修订不变', () async {
        await repository.createTable(_session, _schema());
        await repository.insertRow(
          _session,
          _table,
          {..._cells('A', '原始值'), 'alias': 'occupied'},
          rowId: 'existing',
          expectedRevision: 1,
        );
        final before = await storedTables();
        final events = <TableChangeEvent>[];
        final subscription = repository
            .watchChanges(_session)
            .listen(events.add);
        addTearDown(subscription.cancel);

        await expectLater(
          repository.applyBatch(_session, _table, [
            TableBatchOp.updateCell(
              rowId: 'existing',
              columnId: 'label',
              value: '应当回滚',
            ),
            TableBatchOp.insertRow(rowId: 'invalid', cells: sample.cells),
          ], expectedRevision: 2),
          throwsA(_formatError(sample.error)),
        );
        final unchanged = await readTable();
        expect(unchanged.revision, 2);
        expect(unchanged.rows.single.cells['label'], '原始值');
        expect(await storedTables(), before);
        expect(store.writeAttempts, 2);
        await Future<void>.delayed(Duration.zero);
        expect(events, isEmpty);
      });
    }

    for (final batch in [false, true]) {
      test('${batch ? '批量' : '单次'}写入在存储 CAS 冲突时不覆盖同会话其他表', () async {
        await repository.createTable(_session, _schema());
        await repository.createTable(_session, _schema(id: 'parallel'));
        final concurrent = SqliteTableRepository(
          store: store,
          now: () => clock,
        );
        addTearDown(concurrent.dispose);
        final events = <TableChangeEvent>[];
        final subscription = repository
            .watchChanges(_session)
            .listen(events.add);
        addTearDown(subscription.cancel);
        final gate = store.pauseNextWrite();
        addTearDown(gate.release);
        final losing = batch
            ? repository.applyBatch(_session, _table, [
                TableBatchOp.insertRow(
                  rowId: 'lost-1',
                  cells: _cells('A', '候选一'),
                ),
                TableBatchOp.insertRow(
                  rowId: 'lost-2',
                  cells: _cells('B', '候选二'),
                ),
              ], expectedRevision: 1)
            : repository.insertRow(
                _session,
                _table,
                _cells('A', '候选一'),
                rowId: 'lost-1',
                expectedRevision: 1,
              );
        final rejected = expectLater(
          losing,
          throwsA(_hasIssue(TableRepositoryIssue.conflict)),
        );
        await gate.entered;
        await concurrent.insertRow(
          _session,
          'parallel',
          _cells('P', '并发获胜'),
          rowId: 'winner',
          expectedRevision: 1,
        );
        final winnerSnapshot = await storedTables();
        gate.release();
        await rejected;

        expect(await storedTables(), winnerSnapshot);
        expect((await readTable()).revision, 1);
        expect((await readTable()).rows, isEmpty);
        final winner = (await repository.getTable(_session, 'parallel'))!;
        expect(winner.revision, 2);
        expect(_rowIds(winner.rows), ['winner']);
        expect(store.writeAttempts, 4);
        await Future<void>.delayed(Duration.zero);
        expect(events, isEmpty);
      });
    }

    test('只广播已提交的事件，且按会话和表过滤，不重放既有数据', () async {
      await repository.createTable(_session, _schema());
      final sessionEvents = <TableChangeEvent>[];
      final tableEvents = <TableChangeEvent>[];
      final otherEvents = <TableChangeEvent>[];
      for (final subscription in [
        repository.watchChanges(_session).listen(sessionEvents.add),
        repository
            .watchChanges(_session, tableId: _table)
            .listen(tableEvents.add),
        repository.watchChanges(_otherSession).listen(otherEvents.add),
      ]) {
        addTearDown(subscription.cancel);
      }

      final success = store.pauseNextWrite();
      addTearDown(success.release);
      final committed = repository.applyBatch(_session, _table, [
        TableBatchOp.insertRow(rowId: 'one', cells: _cells('A', '第一行')),
        TableBatchOp.insertRow(rowId: 'two', cells: _cells('B', '第二行')),
      ], expectedRevision: 1);
      await success.entered;
      await Future<void>.delayed(Duration.zero);
      expect((await readTable()).rows, isEmpty);
      expect(sessionEvents, isEmpty);
      expect(tableEvents, isEmpty);
      success.release();
      await committed;
      await Future<void>.delayed(Duration.zero);
      final batchEvent = [
        _session,
        _table,
        TableChangeKind.batch,
        2,
        ['one', 'two'],
      ];
      expect(sessionEvents.map(_change), [batchEvent]);
      expect(tableEvents.map(_change), [batchEvent]);
      expect(_rowIds((await readTable()).rows), ['one', 'two']);
      final beforeFailure = await storedTables();

      final failure = store.pauseNextWrite();
      addTearDown(failure.release);
      final failed = expectLater(
        repository.deleteRow(_session, _table, 'one', expectedRevision: 2),
        throwsA(_hasIssue(TableRepositoryIssue.unavailable)),
      );
      await failure.entered;
      await Future<void>.delayed(Duration.zero);
      expect(tableEvents.map(_change), [batchEvent]);
      failure.release(
        failure: const SqliteStoreException(
          SqliteStoreIssue.unavailable,
          '写盘失败',
        ),
      );
      await failed;
      expect(await storedTables(), beforeFailure);

      await repository.createTable(_session, _schema(id: 'other-table'));
      await repository.createTable(_otherSession, _schema());
      await Future<void>.delayed(Duration.zero);
      expect(sessionEvents.map(_change), [
        batchEvent,
        [_session, 'other-table', TableChangeKind.created, 1, <String>[]],
      ]);
      expect(tableEvents.map(_change), [batchEvent]);
      expect(otherEvents.map(_change), [
        [_otherSession, _table, TableChangeKind.created, 1, <String>[]],
      ]);
    });
  });

  group('提取、提示词、交换与备份', () {
    test('抽取、预审、提交和编辑后的数据可注入、交换并由备份还原', () async {
      final initial = await repository.createTable(
        _session,
        _schema(template: '{{tableId}}/{{tableName}}\n{{rows}}'),
      );
      final draft = _extractor.extract(
        snapshot: initial,
        text: '''
下面是已知物品：
<nyx_table>
{"tableId":"items","rows":[{"编号":"A","名称":"抽取名称","别名":"","分数":2.5}]}
</nyx_table>
<nyx_table>
| 编号 | 名称 | 启用 |
| --- | --- | --- |
| B | 对照物品 | false |
</nyx_table>
''',
        sourceMessageId: 'reply-17',
        sourceSwipeIndex: 3,
        draftId: 'review-items',
      );
      expect(
        (draft.id, draft.sessionId, draft.tableId, draft.expectedRevision),
        ('review-items', _session, _table, 1),
      );
      expect(draft.operations.map((op) => op.kind), [
        TableBatchOpKind.insertRow,
        TableBatchOpKind.insertRow,
      ]);
      final review = _extractor.preview(initial, draft);
      expect(review.revision, 1);
      const first = {
        'key': 'A',
        'label': '抽取名称',
        'alias': '',
        'score': 2.5,
        'active': true,
      };
      const second = {
        'key': 'B',
        'label': '对照物品',
        'alias': null,
        'score': null,
        'active': false,
      };
      expect(review.rows.map((row) => row.cells), [first, second]);
      for (final row in review.rows) {
        expect((row.sourceMessageId, row.sourceSwipeIndex), ('reply-17', 3));
      }
      expect((await readTable()).rows, isEmpty);
      expect((await readTable()).revision, 1);
      expect(store.writeAttempts, 1);

      final committed = await repository.applyBatch(
        _session,
        draft.tableId,
        draft.operations,
        expectedRevision: draft.expectedRevision,
      );
      expect(committed.revision, 2);
      expect(_rowIds(committed.rows), _rowIds(review.rows));
      expect(committed.rows.map((row) => row.cells), [first, second]);
      await expectLater(
        repository.applyBatch(
          _session,
          draft.tableId,
          draft.operations,
          expectedRevision: draft.expectedRevision,
        ),
        throwsA(_hasIssue(TableRepositoryIssue.conflict)),
      );
      expect(() => _extractor.preview(committed, draft), throwsFormatException);

      const editedLabel = '茶杯, "蓝"\n🙂 {{tableName}}';
      final editedFirst = {...first, 'label': editedLabel};
      clock = clock.add(const Duration(seconds: 1));
      final firstId = committed.rows.first.rowId;
      await repository.updateCell(
        _session,
        _table,
        firstId,
        'label',
        editedLabel,
        expectedRevision: 2,
      );
      final edited = await readTable();
      expect(edited.revision, 3);
      expect(edited.rows.map((row) => row.cells), [editedFirst, second]);
      expect(
        (edited.rows.first.sourceMessageId, edited.rows.first.sourceSwipeIndex),
        ('reply-17', 3),
      );
      expect(edited.rows.first.updatedAt, clock);

      await repository.createTable(
        _session,
        _schema(id: 'prefix', order: 10, template: '物品清单'),
      );
      await repository.createTable(
        _session,
        _schema(
          id: 'depth-note',
          columns: const [
            TableColumn(id: 'v', name: '值', type: TableColumnType.text),
          ],
          primaryKey: null,
          position: TableInjectionPosition.atDepth,
          depth: 4,
          order: 25,
          budget: 14,
          template: '{{rows}}',
        ),
      );
      await repository.insertRow(_session, 'depth-note', {
        'v': '甲🙂乙Z',
      }, expectedRevision: 1);
      await repository.createTable(
        _session,
        _schema(id: 'disabled', enabled: false, template: '不应出现'),
      );
      final exportedTables = await repository.exportAllForSession(_session);
      final prompt = const TablePromptFormatter().format(exportedTables);
      expect(
        prompt.systemText,
        '物品清单\nitems/物品\n${jsonEncode(editedFirst)}\n${jsonEncode(second)}',
      );
      final note = prompt.depthNotes.single;
      expect(
        (note.depth, note.order, note.role, note.text),
        (4, 25, PromptRole.system, '{"v":"甲🙂'),
      );
      final noteBytes = utf8.encode(note.text);
      expect(noteBytes, hasLength(13));

      final json = _codec.encodeJson(_session, exportedTables);
      expect(jsonDecode(json), containsPair('format', 'tables@1'));
      final decoded = _codec.decodeJson(json);
      expect(_codec.encodeJson(_session, decoded), json);
      final decodedRow = decoded.first.rows.first;
      expect(decoded.first.revision, 3);
      expect(
        (
          decodedRow.rowId,
          decodedRow.sourceMessageId,
          decodedRow.sourceSwipeIndex,
        ),
        (firstId, 'reply-17', 3),
      );
      expect(decodedRow.cells, editedFirst);
      final csv = _codec.encodeCsv(edited);
      expect(
        csv,
        'key,label,alias,score,active\r\n'
        'A,"茶杯, ""蓝""\n🙂 {{tableName}}","",2.5,true\r\n'
        'B,对照物品,,,false\r\n',
      );
      final decodedCsv = _codec.decodeCsv(csv, edited.schema);
      expect(decodedCsv, [editedFirst, second]);

      // 备份在交换导入前采集，恢复时应替换整个表格分区。
      final temp = await Directory.systemTemp.createTemp('nyx-tables-test-');
      addTearDown(() => temp.delete(recursive: true));
      final stage = Directory('${temp.path}/stage');
      final rollback = Directory('${temp.path}/rollback');
      final backup = TableBackupParticipant(store);
      expect(backup.section, BackupSection.tables);
      final savedSnapshot = await storedTables();
      final archive = await backup.collect(stage);
      expect(archive.skippedEntries, 0);
      final staged = archive.files.single;
      expect(
        await File('${stage.path}/${staged.relativePath}').length(),
        staged.byteCount,
      );
      await backup.validate(stage);

      final imported = await repository.importAllForSession(
        _otherSession,
        decoded,
      );
      expect(imported.map((table) => table.tableId), [
        _table,
        'prefix',
        'depth-note',
        'disabled',
      ]);
      final importedTable = (await repository.getTable(_otherSession, _table))!;
      expect(importedTable.revision, 1);
      expect(_rowIds(importedTable.rows), _rowIds(edited.rows));
      expect(importedTable.rows.map((row) => row.cells), decodedCsv);
      for (final row in importedTable.rows) {
        expect(row.sourceMessageId, isNull);
        expect(row.sourceSwipeIndex, isNull);
      }

      await repository.createTable('csv-session', edited.schema);
      await repository.applyBatch('csv-session', _table, [
        for (final cells in decodedCsv) TableBatchOp.insertRow(cells: cells),
      ], expectedRevision: 1);
      final csvTable = (await repository.getTable('csv-session', _table))!;
      expect(csvTable.revision, 2);
      expect(csvTable.rows.map((row) => row.cells), [editedFirst, second]);
      expect(csvTable.rows.map((row) => row.sourceMessageId), [null, null]);

      clock = clock.add(const Duration(seconds: 1));
      await repository.deleteRow(
        _session,
        _table,
        firstId,
        expectedRevision: 3,
      );
      await store.write(
        namespace: 'unrelated',
        key: 'control',
        document: {'keep': true},
      );
      final beforeRestore = await storedTables();
      final publication = await backup.publish(stage, rollback);
      expect(await storedTables(), savedSnapshot);
      expect(await repository.listTables(_otherSession), isEmpty);
      expect(await repository.listTables('csv-session'), isEmpty);
      final restored = await readTable();
      expect(restored.revision, 3);
      expect(_rowIds(restored.rows), _rowIds(edited.rows));
      expect(restored.rows.map((row) => row.cells), [editedFirst, second]);
      expect(restored.rows.first.sourceMessageId, 'reply-17');
      expect(restored.rows.first.sourceSwipeIndex, 3);
      expect((await store.read('unrelated', 'control'))?.document, {
        'keep': true,
      });

      await publication.rollback();
      expect(await storedTables(), beforeRestore);
      expect((await readTable()).revision, 4);
      expect((await readTable()).rows.single.cells, second);
      expect((await store.read('unrelated', 'control'))?.document, {
        'keep': true,
      });
    });

    test('显式提取块有一个无效即拒绝整份草稿', () async {
      final table = await repository.createTable(_session, _schema());
      expect(
        () => _extractor.extract(
          snapshot: table,
          text:
              '<nyx_table>[{"key":"A","label":"有效"}]</nyx_table>'
              '<nyx_table>{"tableId":"other","rows":[{"key":"B","label":"错误表"}]}</nyx_table>',
          sourceMessageId: 'reply-17',
          sourceSwipeIndex: 0,
        ),
        throwsA(_formatError('目标表')),
      );
      expect(store.writeAttempts, 1);
      expect((await readTable()).rows, isEmpty);
    });

    test('JSON 导入后项冲突时，不写入前面合法的表', () async {
      await repository.createTable(_session, _schema());
      await repository.createTable(_otherSession, _schema(id: 'new-table'));
      await repository.createTable(_otherSession, _schema());
      final incoming = _codec.decodeJson(
        _codec.encodeJson(
          _otherSession,
          await repository.exportAllForSession(_otherSession),
        ),
      );
      final before = await storedTables();
      await expectLater(
        repository.importAllForSession(_session, incoming),
        throwsA(_hasIssue(TableRepositoryIssue.conflict)),
      );
      expect(await storedTables(), before);
      expect(await repository.getTable(_session, 'new-table'), isNull);
      expect(store.writeAttempts, 3);
    });

    test('备份文档伪造会话身份时拒绝恢复，保留当前数据', () async {
      await repository.createTable(_session, _schema());
      final temp = await Directory.systemTemp.createTemp('nyx-tables-invalid-');
      addTearDown(() => temp.delete(recursive: true));
      final stage = Directory('${temp.path}/stage');
      final rollback = Directory('${temp.path}/rollback');
      final backup = TableBackupParticipant(store);
      final archive = await backup.collect(stage);
      final file = File('${stage.path}/${archive.files.single.relativePath}');
      final envelope =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      (envelope['document'] as Map<String, Object?>)['sessionId'] =
          _otherSession;
      await file.writeAsString(jsonEncode(envelope));
      final before = await storedTables();
      await expectLater(
        backup.validate(stage),
        throwsA(_formatError('会话身份不匹配')),
      );
      await expectLater(
        backup.publish(stage, rollback),
        throwsA(_formatError('会话身份不匹配')),
      );
      expect(await storedTables(), before);
      expect(await rollback.exists(), isFalse);
    });
  });
}
