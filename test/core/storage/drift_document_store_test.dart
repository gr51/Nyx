// 验证 Drift 文档存储的共享连接、独立关闭、并发打开与只读快照生命周期。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/drift_document_store.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';

Future<void> _withoutDuplicateDatabaseWarning(
  Future<void> Function() action,
) async {
  final messages = <String>[];
  await runZoned(
    action,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, message) {
        messages.add(message);
        parent.print(zone, message);
      },
    ),
  );
  expect(
    messages.where((message) => message.contains('WARNING (drift)')),
    isEmpty,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late List<DriftDocumentStore> stores;

  DriftDocumentStore open({Future<Directory> Function()? directory}) {
    final store = DriftDocumentStore(
      documentsDirectory: directory ?? () async => root,
    );
    stores.add(store);
    return store;
  }

  final unavailable = isA<SqliteStoreException>().having(
    (error) => error.issue,
    'issue',
    SqliteStoreIssue.unavailable,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-drift-store-');
    stores = [];
  });

  tearDown(() async {
    await Future.wait(stores.map((store) => store.close()));
    await root.delete(recursive: true);
  });

  test(
    'concurrent owners share one database and close independently',
    () async {
      await _withoutDuplicateDatabaseWarning(() async {
        final first = open();
        final second = open();
        final third = open();
        await Future.wait([
          first.read('regression', 'one'),
          second.read('regression', 'one'),
          third.read('regression', 'one'),
        ]);
        expect(
          await first.write(
            namespace: 'regression',
            key: 'one',
            document: {'value': 1},
          ),
          1,
        );
        final closing = first.close();
        expect(identical(closing, first.close()), isTrue);
        await closing;
        expect((await second.read('regression', 'one'))?.document, {
          'value': 1,
        });
        await second.close();
        expect(
          await third.write(
            namespace: 'regression',
            key: 'one',
            document: {'value': 2},
            expectedRevision: 1,
          ),
          2,
        );
        await third.close();
        expect((await open().read('regression', 'one'))?.document, {
          'value': 2,
        });
        await expectLater(
          first.read('regression', 'one'),
          throwsA(unavailable),
        );
      });
    },
  );

  test(
    'closing an owner during open does not invalidate another owner',
    () async {
      final directory = Completer<Directory>();
      final first = open(directory: () => directory.future);
      final second = open(directory: () => directory.future);
      final firstRead = expectLater(
        first.read('regression', 'one'),
        throwsA(unavailable),
      );
      final secondRead = second.read('regression', 'one');
      await Future<void>.delayed(Duration.zero);
      final closing = first.close();
      directory.complete(root);
      await firstRead;
      await closing;
      expect(await secondRead, isNull);
      expect(
        await second.write(
          namespace: 'regression',
          key: 'one',
          document: {'value': 1},
        ),
        1,
      );
    },
  );

  test(
    'failed concurrent opens can retry after the file is repaired',
    () async {
      final first = open();
      final second = open();
      final file = File.fromUri(root.uri.resolve(first.fileName));
      await file.writeAsString('not a SQLite database');
      await Future.wait([
        expectLater(first.read('regression', 'one'), throwsA(anything)),
        expectLater(second.read('regression', 'one'), throwsA(anything)),
      ]);
      await file.delete();
      expect(
        await first.write(
          namespace: 'regression',
          key: 'one',
          document: {'value': 1},
        ),
        1,
      );
      expect((await second.read('regression', 'one'))?.document, {'value': 1});
    },
  );

  test('snapshots stay read-only and do not own the live connection', () async {
    await _withoutDuplicateDatabaseWarning(() async {
      final live = open();
      await live.write(
        namespace: 'regression',
        key: 'one',
        document: {'value': 1},
      );
      final snapshotFile = await live.exportSnapshot(root);
      expect(snapshotFile, isNotNull);
      final snapshot = DriftDocumentStore.snapshot(snapshotFile!);
      stores.add(snapshot);
      expect((await snapshot.read('regression', 'one'))?.document, {
        'value': 1,
      });
      await expectLater(
        snapshot.write(
          namespace: 'regression',
          key: 'one',
          document: {'value': 2},
          expectedRevision: 1,
        ),
        throwsA(unavailable),
      );
      await live.write(
        namespace: 'regression',
        key: 'one',
        document: {'value': 2},
        expectedRevision: 1,
      );
      expect((await snapshot.read('regression', 'one'))?.document, {
        'value': 1,
      });
      await snapshot.close();
      expect((await live.read('regression', 'one'))?.document, {'value': 2});
    });
  });

  test(
    'last close can race a new owner without losing committed data',
    () async {
      var current = open();
      await current.write(
        namespace: 'regression',
        key: 'one',
        document: {'value': 1},
      );
      for (var index = 0; index < 5; index++) {
        final closing = current.close();
        final next = open();
        final read = next.read('regression', 'one');
        await closing;
        expect((await read)?.document, {'value': 1});
        current = next;
      }
    },
  );

  test('shared owners preserve compare-and-swap conflicts', () async {
    final first = open();
    final second = open();
    final results = await Future.wait([
      for (final store in [first, second])
        store
            .write(namespace: 'regression', key: 'one', document: {'value': 1})
            .then<Object>(
              (revision) => revision,
              onError: (Object error) => error,
            ),
    ]);
    expect(results.whereType<int>(), [1]);
    expect(
      results.whereType<SqliteStoreException>().single.issue,
      SqliteStoreIssue.conflict,
    );
  });
}
