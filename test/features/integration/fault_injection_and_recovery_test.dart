// 验证提交故障、迟到写回、会话消息流冷恢复及备份回退的数据一致性。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/sqflite_document_store.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:sqflite/sqflite.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/data/mappers/rule_pack_codec.dart';
import 'package:nyx/features/rules/data/repositories/sqlite_rule_repository.dart';
import 'package:nyx/features/rules/data/services/rule_backup_participant.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/data/services/table_backup_participant.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';

import '../../support/chat_session_storage_fixture.dart';
import '../tables/in_memory_sqlite_document_store.dart';

const _writeFailure = SqliteStoreException(
  SqliteStoreIssue.unavailable,
  '注入 SQLite 写入失败',
);

TableSchema _schema() => TableSchema(
  id: 'items',
  name: '物品',
  columns: const [
    TableColumn(id: 'key', name: '编号', type: TableColumnType.text),
    TableColumn(
      id: 'label',
      name: '名称',
      type: TableColumnType.text,
      required: true,
    ),
  ],
  primaryKeyColumn: 'key',
);

Matcher _tableFailure(TableRepositoryIssue issue) => throwsA(
  isA<TableRepositoryException>().having(
    (error) => error.issue,
    'issue',
    issue,
  ),
);

Matcher _sqliteFailure(SqliteStoreIssue issue) => throwsA(
  isA<SqliteStoreException>().having((error) => error.issue, 'issue', issue),
);

Future<Map<String, Object?>> _records(
  SqliteNamespaceStore store,
  String namespace,
) async => {
  for (final record in await store.readNamespace(namespace))
    record.key: {
      'revision': record.revision,
      'updatedAt': record.updatedAt.toIso8601String(),
      'document': jsonDecode(jsonEncode(record.document)),
    },
};

Future<void> _drainEvents() => Future<void>.delayed(Duration.zero);

RulePack _pack(String name) => RulePack(
  id: 'pack-recovery',
  name: name,
  variableSchema: const VariableSchemaSet(id: 'variables-recovery'),
  rules: const [
    RuleDefinition(
      id: 'rule-recovery',
      name: '恢复规则',
      trigger: RuleTriggerEvent.afterReply,
      actions: [RuleAction.emitNotice(message: '恢复完成')],
    ),
  ],
);

BackupSectionParticipant _participant(
  SqliteNamespaceStore store,
  BackupSection section,
) => switch (section) {
  BackupSection.tables => TableBackupParticipant(store),
  BackupSection.rules => RuleBackupParticipant(store),
  _ => throw ArgumentError.value(section, 'section'),
};

String _namespace(BackupSection section) => switch (section) {
  BackupSection.tables => SqliteTableRepository.namespace,
  BackupSection.rules => SqliteRuleRepository.namespace,
  _ => throw ArgumentError.value(section, 'section'),
};

Future<void> _seedSection(
  SqliteNamespaceStore store,
  BackupSection section,
  String sessionId,
  String label,
) async {
  if (section == BackupSection.tables) {
    final repository = SqliteTableRepository(store: store, now: () => _now);
    try {
      final existing = await repository.getTable(sessionId, 'items');
      if (existing == null) {
        await repository.createTable(sessionId, _schema());
      }
      final table = (await repository.getTable(sessionId, 'items'))!;
      final row = table.rows
          .where((value) => value.rowId == 'row-one')
          .firstOrNull;
      if (row == null) {
        await repository.insertRow(
          sessionId,
          'items',
          {'key': 'one', 'label': label},
          rowId: 'row-one',
          expectedRevision: table.revision,
        );
      } else {
        await repository.updateCell(
          sessionId,
          'items',
          'row-one',
          'label',
          label,
          expectedRevision: table.revision,
        );
      }
    } finally {
      await repository.dispose();
    }
  } else {
    final repository = SqliteRuleRepository(store: store);
    try {
      final existing = await repository.loadPack(sessionId);
      await repository.savePack(
        sessionId,
        _pack(label),
        expectedRevision: existing?.revision,
      );
    } finally {
      await repository.dispose();
    }
  }
}

ChatSessionSnapshot _fixedSnapshot() {
  final date = _now;
  final card = storageCharacter();
  final messages = [
    ChatMessageRecord(
      id: 'msg-user-fixed',
      role: ChatMessageRole.user,
      name: '用户',
      hidden: false,
      mes: '固定问题',
      createdAt: date,
      variables: const [
        {'mood': 'calm'},
      ],
    ),
    ChatMessageRecord(
      id: 'msg-assistant-fixed',
      role: ChatMessageRole.assistant,
      name: card.name,
      hidden: false,
      mes: '候选乙',
      createdAt: date,
      swipes: const ['候选甲', '候选乙'],
      swipeId: 1,
      variables: const [
        {'score': 1},
        {'score': 2},
      ],
    ),
  ];
  return storageSnapshot(
    id: _session,
    character: card,
    turns: const [],
  ).copyWith(
    messageStream: ChatMessageStream(
      messages: messages,
      chatMetadata: const {
        'variables': {
          'chapter': 3,
          'flags': ['met-guide'],
        },
      },
    ),
  );
}

class _LostAcknowledgementStore implements SqliteNamespaceStore {
  _LostAcknowledgementStore(this.delegate);

  final InMemorySqliteDocumentStore delegate;
  bool loseNextAcknowledgement = false;

  @override
  Future<SqliteRecord?> read(String namespace, String key) =>
      delegate.read(namespace, key);

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) =>
      delegate.list(namespace, limit: limit);

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    final revision = await delegate.write(
      namespace: namespace,
      key: key,
      document: document,
      expectedRevision: expectedRevision,
    );
    if (loseNextAcknowledgement) {
      loseNextAcknowledgement = false;
      throw _writeFailure;
    }
    return revision;
  }

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) => delegate.delete(
    namespace: namespace,
    key: key,
    expectedRevision: expectedRevision,
  );

  @override
  Future<List<String>> namespaces() => delegate.namespaces();

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) =>
      delegate.readNamespace(namespace);

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) => delegate.replaceNamespace(
    namespace,
    records,
    expectedRecords: expectedRecords,
  );

  @override
  Future<void> close() => delegate.close();
}

class _UnusedPluginPorts implements NyxPluginHostPorts {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected plugin port: ${invocation.memberName}');
}

const _session = 'session-fault-recovery';
final _now = DateTime.utc(2026, 11, 27, 8);

/// 通过真实 sqflite Dart 驱动发出 SQL，Python 标准库仅替代平台 SQLite 通道。
/// 主机测试需要 Python 3；不新增应用依赖，也不以内存字典模拟事务语义。
final class SqliteProcessHarness {
  late Process _process;
  late StreamIterator<String> _responses;
  DatabaseFactory? _previousFactory;
  final _stderr = StringBuffer();
  int? failBatchAfter;
  bool failNextMutation = false;
  int closedConnections = 0;
  static const _channel = MethodChannel('com.tekartik.sqflite');

  Future<void> start() async {
    _process = await Process.start(Platform.isWindows ? 'python' : 'python3', [
      '-X',
      'utf8',
      '-u',
      '-c',
      r'''
import json, sqlite3, sys
connections = {}
next_id = 0
def operation(db, item):
    cursor = db.execute(item['sql'], item.get('arguments', []))
    method = item['method']
    if method == 'query':
        return [dict(row) for row in cursor.fetchall()]
    if method == 'insert':
        return cursor.lastrowid
    if method in ('update', 'delete'):
        return cursor.rowcount
    return None
for line in sys.stdin:
    try:
        request = json.loads(line)
        method, args = request['method'], request['args']
        if method == 'openDatabase':
            next_id += 1
            db = sqlite3.connect(args['path'], isolation_level=None)
            db.row_factory = sqlite3.Row
            connections[next_id] = db
            result = next_id
        elif method == 'closeDatabase':
            connections.pop(args['id']).close()
            result = None
        elif method == 'options':
            result = None
        elif method == 'batch':
            result = []
            for index, item in enumerate(args['operations']):
                if index == request.get('failBatchAfter'):
                    raise sqlite3.OperationalError('injected disk full during batch')
                result.append({'result': operation(connections[args['id']], item)})
            if args.get('noResult'): result = []
        else:
            result = operation(connections[args['id']], dict(args, method=method))
        print(json.dumps({'result': result}), flush=True)
    except Exception as error:
        print(json.dumps({'error': str(error)}), flush=True)
for db in connections.values(): db.close()
''',
    ]);
    _responses = StreamIterator(
      _process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    _process.stderr.transform(utf8.decoder).listen(_stderr.write);
    _previousFactory = databaseFactoryOrNull;
    databaseFactory = databaseFactorySqflitePlugin;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (failNextMutation &&
              const ['insert', 'update'].contains(call.method)) {
            failNextMutation = false;
            throw PlatformException(
              code: 'sqlite_error',
              message: 'injected disk full',
            );
          }
          final failure = call.method == 'batch' ? failBatchAfter : null;
          if (call.method == 'batch') failBatchAfter = null;
          _process.stdin.writeln(
            jsonEncode({
              'method': call.method,
              'args': call.arguments,
              'failBatchAfter': ?failure,
            }),
          );
          if (!await _responses.moveNext().timeout(
            const Duration(seconds: 15),
          )) {
            throw StateError('SQLite test process stopped: $_stderr');
          }
          final response =
              jsonDecode(_responses.current) as Map<String, dynamic>;
          if (response.containsKey('error')) {
            throw PlatformException(
              code: 'sqlite_error',
              message: response['error'] as String,
            );
          }
          if (call.method == 'closeDatabase') closedConnections++;
          return response['result'];
        });
  }

  Future<void> close() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    databaseFactory = _previousFactory;
    await _process.stdin.close();
    await _process.exitCode.timeout(const Duration(seconds: 15));
    await _responses.cancel();
  }
}

final class _FrozenWriter implements BackupWriterLifecycleOwner {
  _FrozenWriter(this.store);
  final SqliteDocumentStore store;
  final entered = Completer<void>();
  final finish = Completer<void>();
  late Future<void> pending;
  bool paused = false;
  bool retired = false;
  int generation = 0;

  Future<void> accept() {
    if (paused || retired) throw StateError('writer frozen');
    return pending = (() async {
      entered.complete();
      await finish.future;
      await store.write(
        namespace: 'barrier',
        key: 'accepted',
        document: {'ok': true},
      );
    })();
  }

  Future<void> callback(int token) {
    if (paused || retired || token != generation) {
      throw StateError('stale writer');
    }
    return store
        .write(namespace: 'barrier', key: 'late', document: {})
        .then((_) {});
  }

  @override
  void pauseForBackup() {
    paused = true;
    generation++;
  }

  @override
  Future<void> drainForBackup() => pending;
  @override
  Future<void> resumeAfterBackup() async {
    paused = false;
  }

  @override
  void retireAfterRestore() {
    retired = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late InMemorySqliteDocumentStore store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-fault-recovery-');
    store = InMemorySqliteDocumentStore(now: () => _now);
  });
  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  group('生产存储边界故障注入', () {
    test('直接并发 CAS 仅一个成功，异步目录解析也纳入排空且冻结字节', () async {
      final initial = Uint8List.fromList([1]);
      final file = AtomicDocumentFile(
        fileName: 'atomic.json',
        maxBytes: 64,
        documentsDirectory: () async => root,
      );
      await file.replace(expected: null, next: initial);
      final results = await Future.wait([
        for (final value in [2, 3, 4, 5])
          file
              .replace(expected: initial, next: Uint8List.fromList([value]))
              .then(
                (_) => true,
                onError: (Object error) {
                  expect(error, isA<DocumentConflictException>());
                  return false;
                },
              ),
      ]);
      expect(results.where((ok) => ok), hasLength(1));
      final before = (await file.read())!;
      final directory = Completer<Directory>();
      final delayed = AtomicDocumentFile(
        fileName: 'atomic.json',
        maxBytes: 64,
        documentsDirectory: () => directory.future,
      );
      final expected = Uint8List.fromList(before);
      final next = Uint8List.fromList([7]);
      final write = delayed.replace(expected: expected, next: next);
      expected[0] = 99;
      next[0] = 99;
      var drained = false;
      final drain = AtomicDocumentFile.drainWrites().then((_) {
        drained = true;
      });
      await _drainEvents();
      expect(drained, isFalse);
      directory.complete(root);
      await write;
      await drain;
      expect(await file.read(), [7]);
      final failing = AtomicDocumentFile(
        fileName: 'atomic.json',
        maxBytes: 64,
        documentsDirectory: () async =>
            throw const FileSystemException('disk unavailable'),
      );
      await expectLater(
        failing.replace(expected: Uint8List.fromList([7]), next: initial),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.read(), [7]);
      expect(await root.list().length, 1);
    });

    test('冻结立即阻断新写，排空等待已接收写，替换后旧代次永久失效', () async {
      final registry = BackupWriterLifecycleRegistry();
      final writer = _FrozenWriter(store);
      registry.register(writer);
      final write = writer.accept();
      await writer.entered.future;
      final token = writer.generation;
      var acquired = false;
      final leaseFuture = registry.quiesce().then((lease) {
        acquired = true;
        return lease;
      });
      expect(writer.accept, throwsStateError);
      expect(() => writer.callback(token), throwsStateError);
      await _drainEvents();
      expect(acquired, isFalse);
      writer.finish.complete();
      await write;
      final lease = await leaseFuture;
      expect((await store.readNamespace('barrier')).single.key, 'accepted');
      lease.commitReplacement();
      await lease.release();
      expect(() => writer.callback(token), throwsStateError);
      final nextLease = await registry.quiesce();
      await lease.release();
      expect(registry.paused, isTrue);
      await nextLease.release();
      expect((await store.readNamespace('barrier')).single.key, 'accepted');
    });

    test('SQLite 打开失败可重试，批量中途失败与过期 CAS 完整回滚，关闭重开一致', () async {
      final harness = SqliteProcessHarness();
      await harness.start();
      addTearDown(harness.close);
      var failOpen = true;
      final database = SqfliteDocumentStore(
        singleInstance: false,
        documentsDirectory: () async {
          if (failOpen) {
            throw const FileSystemException('injected unavailable directory');
          }
          return root;
        },
      );
      addTearDown(database.close);
      await expectLater(
        database.read('faults', 'one'),
        throwsA(isA<FileSystemException>()),
      );
      failOpen = false;
      expect(
        await database.write(
          namespace: 'faults',
          key: 'one',
          document: {'value': 1},
        ),
        1,
      );
      final before = await _records(database, 'faults');
      harness.failNextMutation = true;
      await expectLater(
        database.write(
          namespace: 'faults',
          key: 'one',
          expectedRevision: 1,
          document: {'value': 2},
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(await _records(database, 'faults'), before);
      final previous = await database.readNamespace('faults');
      final replacement = [
        for (final key in ['two', 'three'])
          SqliteRecord(
            namespace: 'faults',
            key: key,
            document: {'key': key},
            revision: 4,
            updatedAt: _now,
          ),
      ];
      harness.failBatchAfter = 1;
      await expectLater(
        database.replaceNamespace(
          'faults',
          replacement,
          expectedRecords: previous,
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(await _records(database, 'faults'), before);
      await expectLater(
        database.write(
          namespace: 'faults',
          key: 'one',
          expectedRevision: 2,
          document: {},
        ),
        _sqliteFailure(SqliteStoreIssue.conflict),
      );
      await expectLater(
        database.delete(namespace: 'faults', key: 'one', expectedRevision: 2),
        _sqliteFailure(SqliteStoreIssue.conflict),
      );
      final mutableExpectation = previous.toList();
      final publication = database.replaceNamespace(
        'faults',
        replacement,
        expectedRecords: mutableExpectation,
      );
      mutableExpectation.clear();
      await publication;
      final committed = await _records(database, 'faults');
      await expectLater(
        database.replaceNamespace(
          'faults',
          previous,
          expectedRecords: previous,
        ),
        _sqliteFailure(SqliteStoreIssue.conflict),
      );
      await Future.wait([database.close(), database.close()]);
      expect(harness.closedConnections, 1);
      await expectLater(
        database.read('faults', 'two'),
        _sqliteFailure(SqliteStoreIssue.unavailable),
      );
      final reopened = SqfliteDocumentStore(
        singleInstance: false,
        documentsDirectory: () async => root,
      );
      addTearDown(reopened.close);
      expect(await _records(reopened, 'faults'), committed);
    });

    test('打开尚未完成时并发关闭，只关闭一个连接且拒绝迟到读操作', () async {
      final harness = SqliteProcessHarness();
      await harness.start();
      addTearDown(harness.close);
      final directory = Completer<Directory>();
      final database = SqfliteDocumentStore(
        singleInstance: false,
        documentsDirectory: () => directory.future,
      );
      addTearDown(database.close);
      final read = expectLater(
        database.read('faults', 'late'),
        _sqliteFailure(SqliteStoreIssue.unavailable),
      );
      final closing = Future.wait([database.close(), database.close()]);
      directory.complete(root);
      await read;
      await closing;
      expect(harness.closedConnections, 1);
      final reopened = SqfliteDocumentStore(
        singleInstance: false,
        documentsDirectory: () async => root,
      );
      addTearDown(reopened.close);
      expect(await reopened.readNamespace('faults'), isEmpty);
    });

    for (final section in [BackupSection.tables, BackupSection.rules]) {
      test('${section.name} 损坏第二分片或发布中断不会替换半份；并发回滚只执行一次', () async {
        final harness = SqliteProcessHarness();
        await harness.start();
        addTearDown(harness.close);
        final database = SqfliteDocumentStore(
          singleInstance: false,
          documentsDirectory: () async => root,
        );
        addTearDown(database.close);
        final participant = _participant(database, section);
        await _seedSection(database, section, 'session-one', '备份一');
        await _seedSection(database, section, 'session-two', '备份二');
        final stage = Directory('${root.path}/stage');
        final collection = await participant.collect(stage);
        final shard = File(
          '${stage.path}/${collection.files.last.relativePath}',
        );
        final valid = await shard.readAsBytes();
        await _seedSection(database, section, 'session-one', '当前一');
        final before = await _records(database, _namespace(section));
        await shard.writeAsString('{truncated');
        await expectLater(
          participant.publish(stage, Directory('${root.path}/rollback-bad')),
          throwsA(anything),
        );
        expect(await _records(database, _namespace(section)), before);
        await shard.writeAsBytes(valid);
        harness.failBatchAfter = 1;
        await expectLater(
          participant.publish(
            stage,
            Directory('${root.path}/rollback-interrupted'),
          ),
          throwsA(isA<DatabaseException>()),
        );
        expect(await _records(database, _namespace(section)), before);
        final commit = await participant.publish(
          stage,
          Directory('${root.path}/rollback-ok'),
        );
        await Future.wait([commit.rollback(), commit.rollback()]);
        expect(await _records(database, _namespace(section)), before);
      });
    }
  });

  group('SQLite 提交故障与确认丢失', () {
    test('表格写入失败不污染数据、不递增修订、不广播，并可用原修订重试', () async {
      final tables = SqliteTableRepository(store: store, now: () => _now);
      addTearDown(tables.dispose);
      final table = await tables.createTable(_session, _schema());
      final before = await _records(store, SqliteTableRepository.namespace);
      final events = <TableChangeEvent>[];
      final subscription = tables.watchChanges(_session).listen(events.add);
      addTearDown(subscription.cancel);
      final gate = store.pauseNextWrite();
      addTearDown(gate.release);
      final rejected = expectLater(
        tables.insertRow(
          _session,
          'items',
          {'key': 'one', 'label': '失败'},
          rowId: 'row-one',
          expectedRevision: table.revision,
        ),
        _tableFailure(TableRepositoryIssue.unavailable),
      );
      await gate.entered;
      expect(await _records(store, SqliteTableRepository.namespace), before);
      gate.release(failure: _writeFailure);
      await rejected;
      await _drainEvents();
      expect(await _records(store, SqliteTableRepository.namespace), before);
      expect(
        (await tables.getTable(_session, 'items'))!.revision,
        table.revision,
      );
      expect((await tables.getTable(_session, 'items'))!.rows, isEmpty);
      expect(events, isEmpty);

      final saved = await tables.insertRow(
        _session,
        'items',
        {'key': 'one', 'label': '成功'},
        rowId: 'row-one',
        expectedRevision: table.revision,
      );
      await _drainEvents();
      expect(saved.revision, table.revision + 1);
      expect(saved.rows.single.cells['label'], '成功');
      expect(events, hasLength(1));
    });

    test('规则写入失败保留已提交包与修订，不广播且重试只提交一次', () async {
      final rules = SqliteRuleRepository(store: store);
      addTearDown(rules.dispose);
      final revision = await rules.savePack(_session, _pack('原规则'));
      final before = await _records(store, SqliteRuleRepository.namespace);
      final events = <StoredRulePack>[];
      final subscription = rules.watchChanges(_session).listen(events.add);
      addTearDown(subscription.cancel);
      final gate = store.pauseNextWrite();
      addTearDown(gate.release);
      final rejected = expectLater(
        rules.savePack(_session, _pack('失败规则'), expectedRevision: revision),
        _sqliteFailure(SqliteStoreIssue.unavailable),
      );
      await gate.entered;
      expect(await _records(store, SqliteRuleRepository.namespace), before);
      gate.release(failure: _writeFailure);
      await rejected;
      await _drainEvents();
      expect(await _records(store, SqliteRuleRepository.namespace), before);
      final unchanged = (await rules.loadPack(_session))!;
      expect(unchanged.revision, revision);
      expect(
        RulePackCodec.toJson(unchanged.pack),
        RulePackCodec.toJson(_pack('原规则')),
      );
      expect(events, isEmpty);
      expect(
        await rules.savePack(
          _session,
          _pack('新规则'),
          expectedRevision: revision,
        ),
        revision + 1,
      );
      await _drainEvents();
      expect(events, hasLength(1));
      expect(events.single.revision, revision + 1);
    });

    test('表格确认丢失后，旧 CAS 的相同重试与冲突重试均被拒绝', () async {
      final transport = _LostAcknowledgementStore(store);
      final tables = SqliteTableRepository(store: transport, now: () => _now);
      addTearDown(tables.dispose);
      final initial = await tables.createTable(_session, _schema());
      final events = <TableChangeEvent>[];
      final subscription = tables.watchChanges(_session).listen(events.add);
      addTearDown(subscription.cancel);
      transport.loseNextAcknowledgement = true;
      await expectLater(
        tables.insertRow(
          _session,
          'items',
          {'key': 'one', 'label': '已提交'},
          rowId: 'row-one',
          expectedRevision: initial.revision,
        ),
        _tableFailure(TableRepositoryIssue.unavailable),
      );
      final committed = await _records(store, SqliteTableRepository.namespace);
      for (final label in ['已提交', '冲突载荷']) {
        await expectLater(
          tables.insertRow(
            _session,
            'items',
            {'key': 'one', 'label': label},
            rowId: 'row-one',
            expectedRevision: initial.revision,
          ),
          _tableFailure(TableRepositoryIssue.conflict),
        );
      }
      await _drainEvents();
      expect(await _records(store, SqliteTableRepository.namespace), committed);
      final recovered = (await tables.getTable(_session, 'items'))!;
      expect(recovered.revision, initial.revision + 1);
      expect(recovered.rows.single.cells['label'], '已提交');
      expect(events, isEmpty);
      await tables.updateCell(
        _session,
        'items',
        'row-one',
        'label',
        '下一提交',
        expectedRevision: recovered.revision,
      );
      await _drainEvents();
      expect(events, hasLength(1));
    });

    test('规则确认丢失后重读恢复修订，旧 CAS 不重复提交或覆盖更新', () async {
      final transport = _LostAcknowledgementStore(store);
      final rules = SqliteRuleRepository(store: transport);
      addTearDown(rules.dispose);
      final revision = await rules.savePack(_session, _pack('原规则'));
      final events = <StoredRulePack>[];
      final subscription = rules.watchChanges(_session).listen(events.add);
      addTearDown(subscription.cancel);
      transport.loseNextAcknowledgement = true;
      await expectLater(
        rules.savePack(_session, _pack('已提交'), expectedRevision: revision),
        _sqliteFailure(SqliteStoreIssue.unavailable),
      );
      final committed = await _records(store, SqliteRuleRepository.namespace);
      for (final name in ['已提交', '冲突载荷']) {
        await expectLater(
          rules.savePack(_session, _pack(name), expectedRevision: revision),
          _sqliteFailure(SqliteStoreIssue.conflict),
        );
      }
      await _drainEvents();
      expect(await _records(store, SqliteRuleRepository.namespace), committed);
      final recovered = (await rules.loadPack(_session))!;
      expect(recovered.pack.name, '已提交');
      expect(recovered.revision, revision + 1);
      expect(events, isEmpty);
      expect(
        await rules.savePack(
          _session,
          _pack('下一提交'),
          expectedRevision: recovered.revision,
        ),
        revision + 2,
      );
      await _drainEvents();
      expect(events, hasLength(1));
    });
  });

  group('迟到异步写回', () {
    for (final closeSession in [false, true]) {
      test('原生插件${closeSession ? '会话关闭' : '租约撤销'}后，挂起的私有状态写入不能落盘', () async {
        final entered = Completer<void>();
        final release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        var pause = false;
        final states = LocalPluginSessionStateRepository(
          directoryProvider: () async {
            if (pause) {
              entered.complete();
              await release.future;
            }
            return root;
          },
        );
        final bus = NyxEventBus();
        addTearDown(bus.dispose);
        late NyxPluginHostContext host;
        final runtime = NyxPluginRuntimeRegistry(
          sessionId: _session,
          eventBus: bus,
          stateRepository: states,
          ports: _UnusedPluginPorts(),
          startPlugin: (_, context) {
            host = context;
          },
        );
        addTearDown(runtime.dispose);
        final plugin = NyxPluginRelease(
          manifest: PluginManifestV2(
            id: 'recovery_plugin',
            name: '恢复测试插件',
            version: '1.0.0',
            minAppVersion: '1.0.0',
            contributions: PluginContributionManifest(
              permissions: {'storage.local'},
            ),
          ),
          digest: 'a' * 64,
          grantedPermissions: {'storage.local'},
        );
        await runtime.activate(plugin);
        await host.storage.set('counter', 'committed');
        pause = true;
        final rejected = expectLater(
          host.storage.set('counter', 'late'),
          throwsA(
            isA<PluginStateException>().having(
              (e) => e.issue,
              'issue',
              PluginStateIssue.stale,
            ),
          ),
        );
        await entered.future;
        if (closeSession) {
          runtime.dispose();
        } else {
          await runtime.pause(plugin.manifest.id);
        }
        release.complete();
        await rejected;
        pause = false;
        final scope = PluginStateScope(
          sessionId: _session,
          pluginId: plugin.manifest.id,
          digest: plugin.digest,
        );
        expect(await states.get(scope, 'nyx.kv.counter'), 'committed');
        expect(
          await states.read(
            PluginStateScope(
              sessionId: 'session-other',
              pluginId: plugin.manifest.id,
              digest: plugin.digest,
            ),
          ),
          isEmpty,
        );
        final files = await Directory(
          '${root.path}/${LocalPluginSessionStateRepository.directoryName}',
        ).list().toList();
        expect(files, hasLength(1));
        expect(
          files.single.uri.pathSegments.last,
          isNot(startsWith('.pending-')),
        );
        await expectLater(
          host.storage.set('counter', 'still-late'),
          throwsA(isA<PluginStateException>()),
        );
      });
    }
  });

  group('备份分区事务与损坏快照保护', () {
    for (final section in BackupSection.values.where(
      (value) => value == BackupSection.tables || value == BackupSection.rules,
    )) {
      test(
        '${section.name} collect/validate/publish/rollback/finalizeCommit 保留事务边界',
        () async {
          final participant = _participant(store, section);
          await _seedSection(store, section, 'session-one', '原始');
          final namespace = _namespace(section);
          final original = await _records(store, namespace);
          final usage = await participant.measure();
          final stage = Directory('${root.path}/stage-${section.name}');
          final collection = await participant.collect(stage);
          expect(collection.skippedEntries, 0);
          expect(collection.files, hasLength(1));
          expect(usage.section, section);
          expect(usage.entryCount, 1);
          expect(usage.byteCount, greaterThan(0));
          await participant.validate(stage);

          await _seedSection(store, section, 'session-one', '更新');
          await _seedSection(store, section, 'session-two', '额外');
          final changed = await _records(store, namespace);
          expect(changed, hasLength(2));
          final rollback = await participant.publish(
            stage,
            Directory('${root.path}/rollback-${section.name}'),
          );
          expect(await _records(store, namespace), original);
          await rollback.rollback();
          expect(await _records(store, namespace), changed);

          final finalized = await participant.publish(
            stage,
            Directory('${root.path}/rollback-final-${section.name}'),
          );
          expect(await _records(store, namespace), original);
          await finalized.finalizeCommit();
          await finalized.rollback();
          expect(await _records(store, namespace), original);
        },
      );

      test('${section.name} 校验拒绝损坏快照且不触碰原数据', () async {
        final participant = _participant(store, section);
        await _seedSection(store, section, 'session-one', '保留');
        final before = await _records(store, _namespace(section));
        final stage = Directory('${root.path}/invalid-${section.name}');
        final collection = await participant.collect(stage);
        final file = File(
          '${stage.path}/${collection.files.single.relativePath}',
        );
        final raw =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (section == BackupSection.tables) {
          (raw['document'] as Map<String, dynamic>)['sessionId'] =
              'other-session';
        } else {
          (raw['document'] as Map<String, dynamic>)['unknownField'] = true;
        }
        await file.writeAsString(jsonEncode(raw));
        await expectLater(participant.validate(stage), throwsFormatException);
        await expectLater(
          participant.publish(
            stage,
            Directory('${root.path}/invalid-rollback-${section.name}'),
          ),
          throwsFormatException,
        );
        expect(await _records(store, _namespace(section)), before);
      });
    }
  });

  group('ChatMessageStream persistence', () {
    test(
      'messages, swipe variables and session metadata survive a cold reload',
      () async {
        final snapshot = _fixedSnapshot();
        final repository = LocalChatSessionRepository(
          documentsDirectory: () async => root,
        );
        await repository.save(snapshot);

        final coldRepository = LocalChatSessionRepository(
          documentsDirectory: () async => root,
        );
        final loaded = await coldRepository.loadAll();
        expect(loaded.hasUnreadableRecords, isFalse);
        expect(loaded.sessions, hasLength(1));
        final restored = loaded.sessions.single;
        expect(
          ChatSessionMapper.encode(restored),
          ChatSessionMapper.encode(snapshot),
        );
        expect(restored.messageStream.messages.map((message) => message.id), [
          'msg-user-fixed',
          'msg-assistant-fixed',
        ]);
        final assistant = restored.messageStream.messages.last;
        expect(assistant.swipes.length, 2);
        expect(assistant.swipeId, 1);
        expect(assistant.selectedVariables, {'score': 2});
        expect(assistant.variables, [
          {'score': 1},
          {'score': 2},
        ]);
        expect(restored.messageStream.chatMetadata['variables'], {
          'chapter': 3,
          'flags': ['met-guide'],
        });
      },
    );
  });
}
