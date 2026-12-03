// 通过真实表格仓库验证页面的切换、行编辑、提取审阅和消息跳转。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_approval.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';
import 'package:nyx/features/tables/presentation/view_models/tables_view_model.dart';
import 'package:nyx/features/tables/presentation/widgets/table_rows_view.dart';

import 'in_memory_sqlite_document_store.dart';

const _session = 'widget-session';
const _inventory = 'inventory';
const _clues = 'clues';
const _messageId = 'assistant-message-42';
const _candidateId = 'assistant-candidate-42-2';
const _sourceText = '[{"name":"旧地图","quantity":2},{"name":"铜钥匙","quantity":3}]';
const TableApprovalContext _sourceContext = (
  sessionId: _session,
  sessionRevision: 7,
  source: (messageId: _messageId, swipeIndex: 2, candidateValue: _sourceText),
);

TableSchema _schema(String id, String name) => TableSchema(
  id: id,
  name: name,
  columns: const [
    TableColumn(
      id: 'name',
      name: '名称',
      type: TableColumnType.text,
      required: true,
    ),
    TableColumn(
      id: 'quantity',
      name: '数量',
      type: TableColumnType.number,
      defaultValue: 1,
    ),
  ],
);

Future<void> _pumpPage(
  WidgetTester tester,
  SqliteTableRepository repository, {
  TableExtractor? extractor,
  ValueChanged<String>? onJumpToMessageId,
  double width = 480,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  TableApprovalContext? currentSource = _sourceContext;
  var leaseActive = true;
  addTearDown(() {
    leaseActive = false;
    currentSource = null;
  });
  await tester.pumpWidget(
    MaterialApp(
      home: TablesPage(
        repository: repository,
        sessionId: _session,
        extractor: extractor,
        captureApprovalGuard: extractor == null
            ? null
            : (table) => table.sessionId != currentSource?.sessionId
                  ? null
                  : TableApprovalGuard(
                      expected: currentSource!,
                      readCurrent: () => currentSource,
                      isLeaseCurrent: () => leaseActive,
                      sourceCandidateId: _candidateId,
                      readCurrentCandidateId: () =>
                          currentSource?.source == null ? null : _candidateId,
                    ),
        onJumpToMessageId: onJumpToMessageId,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _dialogField(String label) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  ),
);

Future<TableExtractionResult> _extract(TableDocument snapshot) async {
  final draft = const TableExtractionService().extract(
    snapshot: snapshot,
    text: _sourceText,
    sourceMessageId: _messageId,
    sourceSwipeIndex: 2,
    sourceCandidateValue: _sourceText,
    sourceCandidateId: _candidateId,
    sourceSessionRevision: _sourceContext.sessionRevision,
  );
  return (
    operations: draft.operations,
    sourceMessageId: draft.sourceMessageId,
    sourceSwipeIndex: draft.sourceSwipeIndex,
    sourceCandidateId: draft.sourceCandidateId,
    sourceSessionRevision: draft.sourceSessionRevision,
  );
}

void main() {
  late InMemorySqliteDocumentStore store;
  late SqliteTableRepository repository;

  Future<TableDocument> readInventory() async =>
      (await repository.getTable(_session, _inventory))!;

  setUp(() async {
    final now = DateTime.utc(2026, 11, 27);
    store = InMemorySqliteDocumentStore(now: () => now);
    repository = SqliteTableRepository(store: store, now: () => now);
    addTearDown(() async {
      await repository.dispose();
      await store.close();
    });
    await repository.createTable(_session, _schema(_inventory, '背包'));
  });

  testWidgets('切换表格时显示所选表的行，且不写入', (tester) async {
    await repository.insertRow(_session, _inventory, {
      'name': '背包物品',
    }, expectedRevision: 1);
    await repository.createTable(_session, _schema(_clues, '线索'));
    await repository.insertRow(_session, _clues, {
      'name': '线索记录',
    }, expectedRevision: 1);
    final writes = store.writeAttempts;
    await _pumpPage(tester, repository);
    final dropdown = find.byType(DropdownButton<String>);

    expect(tester.widget<DropdownButton<String>>(dropdown).value, _inventory);
    expect(find.text('背包物品'), findsOneWidget);
    expect(find.text('线索记录'), findsNothing);
    await _tap(tester, dropdown);
    await _tap(tester, find.text('线索').last);
    expect(tester.widget<DropdownButton<String>>(dropdown).value, _clues);
    expect(find.text('线索记录'), findsOneWidget);
    expect(find.text('背包物品'), findsNothing);

    await _tap(tester, dropdown);
    await _tap(tester, find.text('背包').last);
    expect(find.text('背包物品'), findsOneWidget);
    expect(find.text('线索记录'), findsNothing);
    expect(store.writeAttempts, writes);
  });

  testWidgets('添加行会校验必填字段并将输入和默认值提交到当前表', (tester) async {
    await _pumpPage(tester, repository);
    expect(find.text('此表还没有数据。'), findsOneWidget);
    await _tap(tester, find.text('添加行'));
    expect(find.byType(AlertDialog), findsOneWidget);
    final name = _dialogField('名称（必填）');
    final quantity = _dialogField('数量');
    expect(tester.widget<TextField>(quantity).controller!.text, '1');

    await _tap(tester, find.widgetWithText(FilledButton, '保存'));
    expect(find.textContaining('不能为空'), findsOneWidget);
    expect((await readInventory()).rows, isEmpty);
    expect(store.writeAttempts, 1);

    await tester.enterText(name, '手工新增物品');
    await _tap(tester, find.widgetWithText(FilledButton, '保存'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('手工新增物品'), findsOneWidget);
    expect(find.text('1 行'), findsOneWidget);
    final saved = await readInventory();
    expect(saved.revision, 2);
    expect(saved.rows.single.cells, {'name': '手工新增物品', 'quantity': 1});
  });

  for (final (label, width) in [('窄屏', 480.0), ('宽屏', 800.0)]) {
    testWidgets('$label点击单元格会打开预填编辑弹窗，保存仅修改该列', (tester) async {
      await repository.insertRow(
        _session,
        _inventory,
        {'name': '待编辑物品', 'quantity': 4},
        rowId: 'original-row',
        sourceMessageId: _messageId,
        sourceSwipeIndex: 1,
        expectedRevision: 1,
      );
      await _pumpPage(tester, repository, width: width);
      await _tap(tester, find.text('待编辑物品'));
      expect(find.text('编辑单元格'), findsOneWidget);
      final field = _dialogField('名称（必填）');
      expect(tester.widget<TextField>(field).controller!.text, '待编辑物品');
      expect(_dialogField('数量'), findsNothing);
      await tester.enterText(field, '已经编辑的物品');
      await _tap(tester, find.widgetWithText(FilledButton, '保存'));

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('已经编辑的物品'), findsOneWidget);
      expect(find.text('待编辑物品'), findsNothing);
      final saved = await readInventory();
      expect(saved.revision, 3);
      final row = saved.rows.single;
      expect(row.cells, {'name': '已经编辑的物品', 'quantity': 4});
      expect(
        (row.rowId, row.sourceMessageId, row.sourceSwipeIndex),
        ('original-row', _messageId, 1),
      );
    });
  }

  testWidgets('抽取保持待审阅；批准后一次提交所有候选行并移除卡片', (tester) async {
    final inputs = <(String, int)>[];
    final guardedStore = InMemorySqliteDocumentStore(
      now: () => DateTime.utc(2026, 11, 27),
    );
    addTearDown(guardedStore.close);
    final guardedRepository = SqliteTableRepository(store: guardedStore);
    addTearDown(guardedRepository.dispose);
    await guardedRepository.createTable(_session, _schema(_inventory, '背包'));
    Future<TableDocument> readGuardedInventory() async =>
        (await guardedRepository.getTable(_session, _inventory))!;
    await _pumpPage(
      tester,
      guardedRepository,
      extractor: (snapshot) {
        inputs.add((snapshot.tableId, snapshot.revision));
        return _extract(snapshot);
      },
    );
    await _tap(tester, find.text('提取数据'));
    expect(inputs, [(_inventory, 1)]);
    expect(find.text('待审阅提取 · 1'), findsOneWidget);
    expect(find.text('旧地图'), findsNothing);
    expect((await readGuardedInventory()).rows, isEmpty);

    await _tap(tester, find.text('2 项待审阅'));
    expect(find.text('审阅提取 · 背包'), findsOneWidget);
    expect(find.text('名称：旧地图'), findsOneWidget);
    expect(find.text('名称：铜钥匙'), findsOneWidget);
    expect(
      (await guardedRepository.getTable(_session, _inventory))!.revision,
      1,
    );
    await _tap(tester, find.widgetWithText(FilledButton, '批准提交'));

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('2 项待审阅'), findsNothing);
    expect(find.textContaining('待审阅提取'), findsNothing);
    expect(find.text('旧地图'), findsOneWidget);
    expect(find.text('铜钥匙'), findsOneWidget);
    final saved = (await guardedRepository.getTable(_session, _inventory))!;
    expect(saved.revision, 2);
    expect(saved.rows.map((row) => row.cells), [
      {'name': '旧地图', 'quantity': 2},
      {'name': '铜钥匙', 'quantity': 3},
    ]);
    expect(
      saved.rows.map((row) => (row.sourceMessageId, row.sourceSwipeIndex)),
      [(_messageId, 2), (_messageId, 2)],
    );
  });

  testWidgets('从草稿和已提交行点击来源消息时，传递对应的消息 ID', (tester) async {
    const existingMessageId = 'existing-message';
    await repository.insertRow(
      _session,
      _inventory,
      {'name': '已有记录'},
      sourceMessageId: existingMessageId,
      expectedRevision: 1,
    );
    final jumped = <String>[];
    await _pumpPage(
      tester,
      repository,
      extractor: _extract,
      onJumpToMessageId: jumped.add,
    );
    await _tap(tester, find.text('来源消息'));
    expect(jumped, [existingMessageId]);

    await _tap(tester, find.text('提取数据'));
    await _tap(tester, find.text('2 项待审阅'));
    final draftLink = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('来源消息'),
    );
    await _tap(tester, draftLink);
    expect(jumped, [existingMessageId, _messageId]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('2 项待审阅'), findsOneWidget);
    expect(
      (await repository.getTable(
        _session,
        _inventory,
      ))!.rows.single.cells['name'],
      '已有记录',
    );
    expect(store.writeAttempts, 2);
  });

  testWidgets('表格修订变化后，待审阅草稿不可批准', (tester) async {
    await _pumpPage(tester, repository, extractor: _extract);
    await _tap(tester, find.text('提取数据'));
    await _tap(tester, find.text('2 项待审阅'));
    final approve = find.widgetWithText(FilledButton, '批准提交');
    expect(tester.widget<FilledButton>(approve).onPressed, isNotNull);

    await repository.insertRow(_session, _inventory, {
      'name': '并发修改',
    }, expectedRevision: 1);
    await tester.pumpAndSettle();
    expect(find.text('表格已变更，请丢弃草稿后重新提取。'), findsOneWidget);
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
    expect(
      (await repository.getTable(
        _session,
        _inventory,
      ))!.rows.single.cells['name'],
      '并发修改',
    );
    expect(store.writeAttempts, 2);
  });

  testWidgets('宽列表格支持横向滚动、数值右对齐，且放大字号下不纵向溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final columns = [
      for (var i = 0; i < 6; i++)
        TableColumn(
          id: 'col_$i',
          name: '很长的第${i + 1}列标题名称',
          type: i == 5 ? TableColumnType.number : TableColumnType.text,
        ),
    ];
    final rows = [
      TableRowRecord(
        rowId: 'r1',
        cells: {
          for (var i = 0; i < 5; i++) 'col_$i': '单元格内容_$i 较长文本测试换行表现',
          'col_5': 42,
        },
        updatedAt: DateTime.utc(2026, 12, 1),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: ListView(
              children: [
                TableRowsGrid(
                  rows: rows,
                  columns: columns,
                  onCellPressed: (_, _) {},
                  onDelete: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final numericCell = tester.widget<Text>(find.text('42'));
    expect(numericCell.textAlign, TextAlign.end);

    final horizontalScroll = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    expect(horizontalScroll, findsOneWidget);
    await tester.drag(horizontalScroll, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏行卡片触控热区不小于 48dp 且审阅弹窗在横屏矮屏下不溢出', (tester) async {
    await repository.insertRow(_session, _inventory, {
      'name': '便携提灯',
      'quantity': 1,
    }, expectedRevision: 1);
    await _pumpPage(tester, repository, extractor: _extract, width: 320);

    final cellFinder = find.ancestor(
      of: find.text('便携提灯'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(cellFinder.first).height, greaterThanOrEqualTo(48));

    await _tap(tester, find.text('提取数据'));
    tester.view.physicalSize = const Size(640, 360);
    await tester.pumpAndSettle();

    await _tap(tester, find.text('2 项待审阅'));
    expect(find.text('审阅提取 · 背包'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
