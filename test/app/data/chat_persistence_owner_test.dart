// 验证共享 SQLite 所有者在备份与退出时完整排空已接受的聊天写入。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/app/data/chat_persistence_owner.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';

import '../../features/tables/in_memory_sqlite_document_store.dart';

const _session = 'session-one';
const _table = 'items';
final _schema = TableSchema(
  id: _table,
  name: '物品',
  columns: const [
    TableColumn(id: 'name', name: '名称', type: TableColumnType.text),
  ],
);

void main() {
  test('暂停等到进行中的表格主提交，拒绝新写入且允许恢复', () async {
    final store = InMemorySqliteDocumentStore(now: DateTime.now);
    final owner = ChatPersistenceOwner(store: store);
    addTearDown(owner.close);
    await owner.tables.createTable(_session, _schema);

    final pending = store.pauseNextWrite();
    final inserting = owner.tables.insertRow(
      _session,
      _table,
      {'name': '茶'},
      expectedRevision: 1,
      rowId: 'row-one',
    );
    await pending.entered;
    addTearDown(pending.release);
    // 6ac4b35：非原子存储先提交表格再写撤销回执，暂停的是表格主提交。
    expect(await store.readNamespace('tables_undo_v1'), isEmpty);
    owner.pauseForBackup();
    var drained = false;
    final draining = owner.drainForBackup().then((_) => drained = true);
    await expectLater(
      owner.cardStorage.setItem(_session, 'late', 'blocked'),
      throwsStateError,
    );
    expect(drained, isFalse);
    // 同会话表格操作串行，经仓库读取会排在暂停的写入之后；直接核对存储未推进。
    expect(
      (await store.readNamespace(SqliteTableRepository.namespace)).single.revision,
      1,
    );

    pending.release();
    expect((await inserting).rows.single.cells['name'], '茶');
    await draining;
    await owner.resumeAfterBackup();
    await owner.cardStorage.setItem(_session, 'after', 'accepted');
    expect(await owner.cardStorage.readAll(_session), {'after': 'accepted'});
  });

  test('关闭等待首次写入与已排队写入，暂停订阅不阻塞连接关闭', () async {
    final store = InMemorySqliteDocumentStore(now: DateTime.now);
    final owner = ChatPersistenceOwner(store: store);
    final listener = owner.tables.watchChanges(_session).listen((_) {})..pause();
    addTearDown(listener.cancel);
    final pending = store.pauseNextWrite();
    final first = owner.cardStorage.setItem(_session, 'first', 'one');
    final second = owner.cardStorage.setItem(_session, 'second', 'two');
    await pending.entered;
    addTearDown(pending.release);

    final closing = owner.close();
    expect(identical(closing, owner.close()), isTrue);
    await expectLater(owner.cardStorage.readAll(_session), throwsStateError);
    expect(await store.namespaces(), isEmpty);

    pending.release();
    await first;
    await second;
    await closing;
    await expectLater(store.namespaces(), throwsA(isA<SqliteStoreException>()));
    await owner.resumeAfterBackup();
    await expectLater(
      owner.cardStorage.setItem(_session, 'late', 'blocked'),
      throwsStateError,
    );
  });
}
