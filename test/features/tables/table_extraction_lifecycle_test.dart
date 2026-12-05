// 覆盖表格提取审阅、事务提交、重试去重、撤销、注入与互操作闭环。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/data/services/table_backup_participant.dart';
import 'package:nyx/features/tables/domain/models/table_approval.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/services/table_exchange_codec.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/domain/services/table_prompt_formatter.dart';
import 'package:nyx/features/tables/presentation/view_models/tables_view_model.dart';

import 'in_memory_sqlite_document_store.dart';

const _session = 'lifecycle-session';
const _extractor = TableExtractionService();
const _codec = TableExchangeCodec();

TableSchema _schema({int budget = 4096}) => TableSchema(
  id: 'facts',
  name: '事实表',
  columns: const [
    TableColumn(
      id: 'name',
      name: '名称',
      type: TableColumnType.text,
      required: true,
    ),
    TableColumn(id: 'amount', name: '数量', type: TableColumnType.number),
  ],
  promptTemplate: '{{tableName}}\n{{rows}}',
  tokenBudget: budget,
);

void main() {
  late InMemorySqliteDocumentStore store;
  late SqliteTableRepository repository;

  setUp(() async {
    store = InMemorySqliteDocumentStore(now: () => DateTime.utc(2026, 11, 28));
    repository = SqliteTableRepository(
      store: store,
      now: () => DateTime.utc(2026, 11, 28),
    );
    addTearDown(() async {
      await repository.dispose();
      await store.close();
    });
    await repository.createTable(_session, _schema());
  });

  test('提取重试重放不重复插行或推进修订', () async {
    final snapshot = (await repository.getTable(_session, 'facts'))!;
    final first = _extractor.extract(
      snapshot: snapshot,
      text: '[{"name":"灵石","amount":12},{"name":"玉佩"}]',
      sourceMessageId: 'reply-1',
      sourceSwipeIndex: 2,
    );
    final committed = await repository.applyBatch(
      _session,
      'facts',
      first.operations,
      expectedRevision: 1,
    );
    final retry = _extractor.extract(
      snapshot: committed,
      text: '[{"name":"玉佩"},{"amount":12,"name":"灵石"}]',
      sourceMessageId: 'reply-1',
      sourceSwipeIndex: 2,
    );
    expect(
      retry.operations.map((op) => op.rowId),
      first.operations.reversed.map((op) => op.rowId),
    );
    final replayed = await repository.applyBatch(
      _session,
      'facts',
      retry.operations,
      expectedRevision: retry.expectedRevision,
    );
    expect(replayed.rows, hasLength(2));
    expect(replayed.revision, 2);
    expect(store.writeAttempts, 2);
  });

  test('消息编辑与候选切换使待审草稿过期，包括提取期间的变更', () async {
    final sourceChanges = StreamController<TableSourceChange>(sync: true);
    final extraction = Completer<TableExtractionResult?>();
    const originalText = '[{"name":"旧文本"}]';
    TableApprovalContext? currentSource = (
      sessionId: _session,
      sessionRevision: 1,
      source: (
        messageId: 'reply-edit',
        swipeIndex: 0,
        candidateValue: originalText,
      ),
    );
    var leaseActive = true;
    TableApprovalGuard? captureGuard(TableDocument table) {
      final expected = currentSource;
      if (expected == null || table.sessionId != expected.sessionId) {
        return null;
      }
      return TableApprovalGuard(
        expected: expected,
        readCurrent: () => currentSource,
        isLeaseCurrent: () => leaseActive,
      );
    }

    final model = TablesViewModel(
      repository,
      sessionId: _session,
      extractor: (_) => extraction.future,
      captureApprovalGuard: captureGuard,
      sourceChanges: sourceChanges.stream,
    );
    addTearDown(() async {
      leaseActive = false;
      currentSource = null;
      model.dispose();
      await sourceChanges.close();
    });
    await model.load();
    final pending = model.extractSelected();
    currentSource = (
      sessionId: _session,
      sessionRevision: 2,
      source: (
        messageId: 'reply-edit',
        swipeIndex: 0,
        candidateValue: '[{"name":"编辑后的文本"}]',
      ),
    );
    sourceChanges.add((messageId: 'reply-edit', activeSwipeIndex: null));
    extraction.complete((
      operations: [
        TableBatchOp.insertRow(cells: const {'name': '旧文本'}),
      ],
      sourceMessageId: 'reply-edit',
      sourceSwipeIndex: 0,
      sourceCandidateId: null,
      sourceSessionRevision: 1,
    ));
    await pending;
    final edited = model.drafts.single;
    expect(model.isDraftStale(edited.id), isTrue);
    expect(await model.approveDraft(edited.id), isFalse);

    final current = model.selectedTable!;
    const alternateText = '[{"name":"候选一"}]';
    currentSource = (
      sessionId: _session,
      sessionRevision: 3,
      source: (
        messageId: 'reply-swipe',
        swipeIndex: 1,
        candidateValue: alternateText,
      ),
    );
    final alternateGuard = captureGuard(current)!;
    final extracted = _extractor.extract(
      snapshot: current,
      text: alternateText,
      sourceMessageId: 'reply-swipe',
      sourceSwipeIndex: 1,
      sourceSessionRevision: alternateGuard.expected.sessionRevision,
    );
    final alternate = TableExtractionDraft(
      id: extracted.id,
      sessionId: extracted.sessionId,
      tableId: extracted.tableId,
      expectedRevision: extracted.expectedRevision,
      operations: extracted.operations,
      sourceMessageId: extracted.sourceMessageId,
      sourceSwipeIndex: extracted.sourceSwipeIndex,
      sourceCandidateValue: extracted.sourceCandidateValue,
      sourceSessionRevision: extracted.sourceSessionRevision,
      approvalGuard: alternateGuard,
    );
    model.enqueueDraft(alternate);
    sourceChanges.add((messageId: 'reply-swipe', activeSwipeIndex: 1));
    expect(model.isDraftStale(alternate.id), isFalse);
    currentSource = (
      sessionId: _session,
      sessionRevision: 4,
      source: (
        messageId: 'reply-swipe',
        swipeIndex: 2,
        candidateValue: '[{"name":"候选二"}]',
      ),
    );
    sourceChanges.add((messageId: 'reply-swipe', activeSwipeIndex: 2));
    expect(model.isDraftStale(alternate.id), isTrue);
    expect(await model.approveDraft(alternate.id), isFalse);
    expect(store.writeAttempts, 1);
  });

  test('批量事务失败时整批回滚，过期修订拒绝覆盖', () async {
    final committed = await repository.applyBatch(_session, 'facts', [
      TableBatchOp.insertRow(rowId: 'one', cells: const {'name': '一'}),
    ], expectedRevision: 1);
    final writes = store.writeAttempts;
    await expectLater(
      repository.applyBatch(_session, 'facts', [
        TableBatchOp.insertRow(rowId: 'two', cells: const {'name': '二'}),
        TableBatchOp.insertRow(rowId: 'bad', cells: const {'name': ''}),
      ], expectedRevision: committed.revision),
      throwsFormatException,
    );
    await expectLater(
      repository.deleteRow(_session, 'facts', 'one', expectedRevision: 1),
      throwsA(isA<TableRepositoryException>()),
    );
    final current = (await repository.getTable(_session, 'facts'))!;
    expect(current.revision, 2);
    expect(current.rows.map((row) => row.rowId), ['one']);
    expect(store.writeAttempts, writes);
  });

  test('撤销恢复原始行并递增修订，后续手工编辑后拒绝覆盖', () async {
    final initial = await repository.insertRow(
      _session,
      'facts',
      const {'name': '旧值', 'amount': 1},
      rowId: 'manual',
      expectedRevision: 1,
    );
    final extraction = _extractor.extract(
      snapshot: initial,
      text: '[{"name":"新值","amount":2}]',
      sourceMessageId: 'reply-2',
      sourceSwipeIndex: 1,
    );
    final committed = await repository.applyBatch(_session, 'facts', [
      TableBatchOp.updateCell(
        rowId: 'manual',
        columnId: 'name',
        value: '待撤销的修改',
      ),
      ...extraction.operations,
    ], expectedRevision: initial.revision);
    final restored = await repository.undoLastCommit(
      _session,
      'facts',
      expectedRevision: committed.revision,
    );
    expect(restored.revision, committed.revision + 1);
    expect(restored.rows.map((row) => row.rowId), ['manual']);
    expect(restored.rows.single.cells['name'], '旧值');
    expect(restored.rows.single.updatedAt, initial.rows.single.updatedAt);
    expect(
      repository.canUndoCommit(_session, 'facts', restored.revision),
      isFalse,
    );

    final secondCommit = await repository.applyBatch(_session, 'facts', [
      TableBatchOp.insertRow(rowId: 'later', cells: const {'name': '新提交'}),
    ], expectedRevision: restored.revision);
    final secondRepository = SqliteTableRepository(
      store: store,
      now: () => DateTime.utc(2026, 11, 28),
    );
    addTearDown(secondRepository.dispose);
    final next = await secondRepository.updateCell(
      _session,
      'facts',
      'manual',
      'name',
      '后续手工编辑',
      expectedRevision: secondCommit.revision,
    );
    await expectLater(
      repository.undoLastCommit(
        _session,
        'facts',
        expectedRevision: next.revision,
      ),
      throwsA(
        isA<TableRepositoryException>().having(
          (error) => error.issue,
          'issue',
          TableRepositoryIssue.conflict,
        ),
      ),
    );
    final current = (await repository.getTable(_session, 'facts'))!;
    expect(current.rows, hasLength(2));
    expect(current.rows.first.cells['name'], '后续手工编辑');
  });

  for (final load in ['直接撤销', 'getTable', 'listTables']) {
    test('冷重建仓储后通过 $load 恢复单步撤销，消费后再次冷重建也不能重放', () async {
      final before = await repository.insertRow(
        _session,
        'facts',
        const {'name': '原始数据', 'amount': 7},
        rowId: 'original',
        sourceMessageId: 'original-reply',
        sourceSwipeIndex: 3,
        expectedRevision: 1,
      );
      final committed = await repository.applyBatch(_session, 'facts', [
        const TableBatchOp.deleteRow(rowId: 'original'),
        TableBatchOp.insertRow(rowId: 'new', cells: const {'name': '新数据'}),
      ], expectedRevision: before.revision);
      expect(await store.readNamespace('tables_undo_v1'), hasLength(1));
      // 表格分区仍是原来的严格交换格式，备份校验不接触辅助回执。
      final backup = TableBackupParticipant(store);
      final tableRecords = await store.readNamespace(backup.namespace);
      expect(tableRecords, hasLength(1));
      backup.validateDocument(tableRecords.single);

      await repository.dispose();
      repository = SqliteTableRepository(store: store);
      if (load == 'getTable') {
        expect((await repository.getTable(_session, 'facts'))!.revision, 3);
      } else if (load == 'listTables') {
        expect((await repository.listTables(_session)).single.revision, 3);
      }
      if (load != '直接撤销') {
        expect(
          repository.canUndoCommit(_session, 'facts', committed.revision),
          isTrue,
        );
      }
      final restored = await repository.undoLastCommit(
        _session,
        'facts',
        expectedRevision: committed.revision,
      );
      expect(restored.revision, committed.revision + 1);
      expect(
        _codec.encodeDocument(_session, [restored])['tables'],
        _codec.encodeDocument(_session, [
          TableDocument(
            sessionId: _session,
            tableId: 'facts',
            schema: before.schema,
            rows: before.rows,
            revision: restored.revision,
          ),
        ])['tables'],
      );
      expect(await store.readNamespace('tables_undo_v1'), isEmpty);
      expect(
        repository.canUndoCommit(_session, 'facts', restored.revision),
        isFalse,
      );

      await repository.dispose();
      repository = SqliteTableRepository(store: store);
      await repository.listTables(_session);
      expect(
        repository.canUndoCommit(_session, 'facts', restored.revision),
        isFalse,
      );
      await expectLater(
        repository.undoLastCommit(
          _session,
          'facts',
          expectedRevision: restored.revision,
        ),
        throwsA(
          isA<TableRepositoryException>().having(
            (error) => error.issue,
            'issue',
            TableRepositoryIssue.notFound,
          ),
        ),
      );
    });
  }

  test('冷恢复后拒绝修订冲突且保留数据和回执，正确修订仍能撤销', () async {
    final committed = await repository.insertRow(_session, 'facts', const {
      'name': '保留的数据',
    }, expectedRevision: 1);
    final receipts = await store.readNamespace('tables_undo_v1');
    await repository.dispose();
    repository = SqliteTableRepository(store: store);
    await expectLater(
      repository.undoLastCommit(_session, 'facts', expectedRevision: 1),
      throwsA(
        isA<TableRepositoryException>().having(
          (error) => error.issue,
          'issue',
          TableRepositoryIssue.conflict,
        ),
      ),
    );
    expect(
      (await repository.getTable(_session, 'facts'))!.revision,
      committed.revision,
    );
    expect(
      (await store.readNamespace('tables_undo_v1')).single.document,
      receipts.single.document,
    );
    final restored = await repository.undoLastCommit(
      _session,
      'facts',
      expectedRevision: committed.revision,
    );
    expect(restored.rows, isEmpty);
  });

  test('失败提交恢复旧回执，冷恢复后仍只撤销上次成功提交', () async {
    final committed = await repository.insertRow(
      _session,
      'facts',
      const {'name': '已提交'},
      rowId: 'saved',
      expectedRevision: 1,
    );
    final gate = store.pauseNextWrite();
    addTearDown(gate.release);
    final failed = expectLater(
      repository.updateCell(
        _session,
        'facts',
        'saved',
        'name',
        '失败的修改',
        expectedRevision: committed.revision,
      ),
      throwsA(isA<TableRepositoryException>()),
    );
    await gate.entered;
    gate.release(
      failure: const SqliteStoreException(SqliteStoreIssue.unavailable, '写盘失败'),
    );
    await failed;
    await repository.dispose();
    repository = SqliteTableRepository(store: store);
    final restored = await repository.undoLastCommit(
      _session,
      'facts',
      expectedRevision: committed.revision,
    );
    expect(restored.rows, isEmpty);
    expect(restored.revision, committed.revision + 1);
  });

  test('外部移除表格后加载清理回执，重新创建同 ID 表不会继承撤销', () async {
    await repository.insertRow(_session, 'facts', const {
      'name': '即将删除',
    }, expectedRevision: 1);
    final records = await store.readNamespace(SqliteTableRepository.namespace);
    await store.write(
      namespace: SqliteTableRepository.namespace,
      key: records.single.key,
      document: _codec.encodeDocument(_session, []),
      expectedRevision: records.single.revision,
    );
    await repository.dispose();
    repository = SqliteTableRepository(store: store);
    expect(await repository.listTables(_session), isEmpty);
    expect(await store.readNamespace('tables_undo_v1'), isEmpty);
    final recreated = await repository.createTable(_session, _schema());
    expect(
      repository.canUndoCommit(_session, 'facts', recreated.revision),
      isFalse,
    );
  });

  test('swipe 来源过滤、空表跳过和预算裁剪可解释且稳定', () async {
    final empty = (await repository.getTable(_session, 'facts'))!;
    expect(const TablePromptFormatter().format([empty]).systemText, isEmpty);
    await repository.applyBatch(_session, 'facts', [
      for (final (id, name, swipe) in [
        ('b', '乙', 2),
        ('a', '甲', 1),
        ('c', '丙', 2),
      ])
        TableBatchOp.insertRow(
          rowId: id,
          cells: {'name': name, 'amount': 1},
          sourceMessageId: 'reply',
          sourceSwipeIndex: swipe,
        ),
    ], expectedRevision: 1);
    final table = (await repository.getTable(_session, 'facts'))!;
    final contribution = const TablePromptFormatter().format(
      [table],
      activeSwipesByMessageId: const {'reply': 2},
    );
    expect(contribution.systemText, contains('"乙"'));
    expect(contribution.systemText, contains('"丙"'));
    expect(contribution.systemText, isNot(contains('"甲"')));

    final shortBudget = TableDocument(
      sessionId: table.sessionId,
      tableId: table.tableId,
      schema: _schema(budget: 60),
      rows: table.rows,
      revision: table.revision,
    );
    final clipped = const TablePromptFormatter().format([
      shortBudget,
    ]).systemText;
    expect(clipped, contains('预算已裁剪'));
    expect(utf8.encode(clipped).length, lessThanOrEqualTo(60));
    expect(
      const TablePromptFormatter().format([shortBudget]).systemText,
      clipped,
    );
    final tinyBudget = TableDocument(
      sessionId: table.sessionId,
      tableId: table.tableId,
      schema: _schema(budget: 1),
      rows: table.rows,
      revision: table.revision,
    );
    expect(const TablePromptFormatter().format([tinyBudget]).systemText, '.');
  });

  test('CSV 报告未知列和唯一值冲突，切换为新建可保留原始文本', () async {
    await repository.createTable(
      _session,
      TableSchema(
        id: 'items',
        name: '物品表',
        primaryKeyColumn: 'name',
        columns: _schema().columns,
      ),
    );
    final existing = await repository.insertRow(_session, 'items', const {
      'name': '灵石',
      'amount': 10,
    }, expectedRevision: 1);
    final model = TablesViewModel(repository, sessionId: _session);
    addTearDown(model.dispose);
    await model.load();
    expect(await model.importCsv(existing, 'name,number\n灵石,12'), isFalse);
    expect(model.actionError, contains('CSV 未知列：number'));
    expect(model.actionError, contains('CSV 缺少列：amount'));
    const csv = 'name,amount\n灵石,012\n玉佩,';
    expect(
      await model.importCsv(existing, 'name,amount\n玉佩,1\n灵石,12'),
      isFalse,
    );
    expect(model.actionError, contains('CSV 与当前表冲突'));
    expect((await repository.getTable(_session, 'items'))!.rows, hasLength(1));
    expect(await model.importCsvAsNewTable(csv, '新物品表'), isTrue);
    final created = model.selectedTable!;
    expect(created.schema.name, '新物品表');
    expect(created.rows.map((row) => row.cells['amount']), ['012', null]);
    expect(created.rows.map((row) => row.rowId).toSet(), hasLength(2));
  });

  test('JSON 往返保留 schema、稳定行 ID 与来源坐标；CSV 单元格往返', () async {
    await repository.insertRow(
      _session,
      'facts',
      const {'name': '带逗号,与换行\n文本', 'amount': 3},
      rowId: 'stable-row',
      sourceMessageId: 'reply-3',
      sourceSwipeIndex: 4,
      expectedRevision: 1,
    );
    final tables = await repository.exportAllForSession(_session);
    final json = _codec.encodeJson(_session, tables);
    final decoded = _codec.decodeJson(json).single;
    expect(_codec.encodeJson(_session, [decoded]), json);
    expect(decoded.rows.single.rowId, 'stable-row');
    expect(decoded.rows.single.sourceMessageId, 'reply-3');
    expect(decoded.rows.single.sourceSwipeIndex, 4);
    final csvRows = _codec.decodeCsv(_codec.encodeCsv(decoded), decoded.schema);
    expect(csvRows.single['name'], '带逗号,与换行\n文本');
    expect(csvRows.single['amount'], 3);
  });

  test('千行查询支持稳定分页并在宽松性能边界内完成', () async {
    await repository.applyBatch(_session, 'facts', [
      for (var index = 0; index < 1000; index++)
        TableBatchOp.insertRow(
          rowId: 'row-${index.toString().padLeft(4, '0')}',
          cells: {'name': '物品 $index', 'amount': index},
        ),
    ], expectedRevision: 1);
    final stopwatch = Stopwatch()..start();
    final page = await repository.queryRows(
      _session,
      'facts',
      TableQuery(sortByColumn: 'amount', offset: 400, limit: 40),
    );
    stopwatch.stop();
    expect(page, hasLength(40));
    expect(page.first.cells['amount'], 400);
    expect(page.last.cells['amount'], 439);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });
}
