// 验证本地回收站五类往返、快照冻结、自动过期、并发取出和容量边界。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';

import '../../support/trash_test_store.dart';

void main() {
  late Directory root;
  late DateTime now;
  late TrashTestStore store;
  late LocalTrashRepository repository;

  AtomicDocumentFile document() => AtomicDocumentFile(
    fileName: LocalTrashRepository.documentFileName,
    maxBytes: LocalTrashRepository.maxBytes,
    documentsDirectory: () async => root,
  );

  LocalTrashRepository openRepository() => LocalTrashRepository(
    document: document(),
    store: store,
    clock: () => now,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-trash-');
    now = DateTime.utc(2026, 11, 26, 12);
    store = TrashTestStore(now: () => now);
    repository = openRepository();
  });

  tearDown(() async {
    await repository.close();
    await AtomicDocumentFile.drainWrites();
    await store.close();
    await root.delete(recursive: true);
  });

  /// 汇总索引与分块行，忽略时间戳，用于确认失败路径没有改动任何持久内容。
  Future<String> storedSnapshot() async => jsonEncode({
    for (final namespace in [
      LocalTrashRepository.namespace,
      LocalTrashRepository.payloadNamespace,
    ])
      namespace: [
        for (final row in await store.readNamespace(namespace))
          {
            'key': row.key,
            'revision': row.revision,
            'document': row.document,
          },
      ],
  });

  test('restoration keeps the snapshot until success and serializes retries', () async {
    final item = TrashItem(id: 'restore', category: TrashItemCategory.session,
      originalId: 's1', title: '恢复测试', deletedAt: now, payload: {'version': 1});
    await repository.moveToTrash(item);
    final before = await storedSnapshot();
    expect(await repository.restore(item.id, (_) async => false), isFalse);
    expect(await storedSnapshot(), before);
    await expectLater(repository.restore(item.id, (_) async {
      throw const FormatException('Invalid snapshot');
    }), throwsFormatException);
    expect(await storedSnapshot(), before);

    var calls = 0;
    final second = openRepository();
    Future<bool> restore(TrashItem restored) async {
      calls++;
      expect(restored.payload, {'version': 1});
      // The durable snapshot remains available throughout target restoration.
      expect(await storedSnapshot(), before);
      return true;
    }
    final result = await Future.wait([
      repository.restore(item.id, restore), second.restore(item.id, restore),
    ]);
    expect(result, [true, false]);
    expect(calls, 1);
    expect(await repository.takeForRestore(item.id), isNull);
    expect(await repository.permanentlyDelete(item.id), isFalse);
    await second.close();
  });

  test('permanent deletion is idempotent across concurrent repositories', () async {
    await repository.moveToTrash(TrashItem(id: 'delete', category: TrashItemCategory.character,
      originalId: 'c1', title: '删除测试', deletedAt: now, payload: {}));
    final second = openRepository();
    final result = await Future.wait([
      repository.permanentlyDelete('delete'), second.permanentlyDelete('delete'),
    ]);
    expect(result, [true, false]);
    expect(await repository.list(), isEmpty);
    expect(await repository.permanentlyDelete('delete'), isFalse);
    await second.close();
  });

  test('corrupt storage is never overwritten by restore or delete', () async {
    // 缺少完成标记的现有行会让迁移拒绝打开，后续操作必须保持这份损坏内容。
    store.seed(LocalTrashRepository.namespace, 'item:corrupt', {'version': 1});
    final before = await storedSnapshot();
    var calls = 0;
    await expectLater(repository.restore('id', (_) async { calls++; return true; }), throwsFormatException);
    await expectLater(repository.permanentlyDelete('id'), throwsFormatException);
    await expectLater(repository.cleanExpired(), throwsFormatException);
    expect(calls, 0);
    expect(await storedSnapshot(), before);
  });

  test(
    'round trips all five categories and freezes the initial snapshot',
    () async {
      final nested = <String, Object?>{
        'items': <Object?>[
          <String, Object?>{'value': 1},
        ],
      };
      for (final category in TrashItemCategory.values) {
        await repository.moveToTrash(
          TrashItem(
            id: 'trash-${category.name}',
            category: category,
            originalId: '${category.name}-original',
            title: '${category.name} title',
            deletedAt: now.subtract(
              Duration(minutes: TrashItemCategory.values.indexOf(category)),
            ),
            payload: category == TrashItemCategory.character
                ? nested
                : {'category': category.name},
          ),
        );
      }
      (nested['items'] as List).add(2);
      (nested['items'] as List).first['value'] = 9;

      final all = await repository.list();
      expect(all, hasLength(5));
      expect(
        all.map((item) => item.category).toSet(),
        TrashItemCategory.values.toSet(),
      );
      final character = await repository.list(
        category: TrashItemCategory.character,
      );
      expect(character.single.payload, {
        'items': [
          {'value': 1},
        ],
      });
      expect(
        await repository.list(category: TrashItemCategory.session),
        hasLength(1),
      );

      final restored = await repository.takeForRestore('trash-session');
      expect(restored?.originalId, 'session-original');
      expect(await repository.takeForRestore('trash-session'), isNull);
      expect(
        await repository.list(category: TrashItemCategory.session),
        isEmpty,
      );

      final restarted = openRepository();
      expect(await restarted.list(), hasLength(4));
      await restarted.close();
    },
  );

  test(
    'expires at exactly thirty days on every mutating entry point',
    () async {
      final fresh = TrashItem(
        id: 'fresh',
        category: TrashItemCategory.preset,
        originalId: 'p1',
        title: 'Fresh',
        deletedAt: now,
        payload: {'version': 1},
      );
      await repository.moveToTrash(fresh);
      now = now.add(TrashItem.retention - const Duration(seconds: 1));
      expect(await repository.list(), hasLength(1));

      now = now.add(const Duration(seconds: 1));
      expect(await repository.list(), isEmpty);
      final rows = await store.readNamespace(LocalTrashRepository.namespace);
      // 过期清理只保留迁移完成标记，不留下任何条目索引或分块。
      expect(rows.map((row) => row.key), ['meta:manifest']);
    },
  );

  test('restore refuses an item already at its expiration boundary', () async {
    await repository.moveToTrash(
      TrashItem(
        id: 'old',
        category: TrashItemCategory.worldbook,
        originalId: 'w1',
        title: 'Worldbook',
        deletedAt: now,
        payload: {},
      ),
    );
    now = now.add(TrashItem.retention);
    expect(await repository.takeForRestore('old'), isNull);
    expect(await repository.permanentlyDelete('old'), isFalse);
    expect(await repository.cleanExpired(), 0);
  });

  test(
    'rejects items that are already expired instead of admitting them',
    () async {
      await expectLater(
        repository.moveToTrash(
          TrashItem(
            id: 'expired',
            category: TrashItemCategory.regex,
            originalId: 'r1',
            title: 'Expired',
            deletedAt: now.subtract(TrashItem.retention),
            payload: {},
          ),
        ),
        throwsArgumentError,
      );
      expect(await repository.list(), isEmpty);
    },
  );

  test('never returns the same item from concurrent restore takers', () async {
    final second = openRepository();
    await repository.moveToTrash(
      TrashItem(
        id: 'once',
        category: TrashItemCategory.session,
        originalId: 's1',
        title: 'Session',
        deletedAt: now,
        payload: {'saved': true},
      ),
    );
    final results = await Future.wait([
      repository.takeForRestore('once'),
      second.takeForRestore('once'),
    ]);
    expect(results.whereType<TrashItem>(), hasLength(1));
    expect(results.where((item) => item == null), hasLength(1));
    expect(await repository.list(), isEmpty);
    await second.close();
  });

  test(
    'enforces item count, duplicate id, payload and encoded document limits',
    () async {
      for (var index = 0; index < LocalTrashRepository.maxItems; index++) {
        await repository.moveToTrash(
          TrashItem(
            id: 'item-$index',
            category: TrashItemCategory.session,
            originalId: 'session-$index',
            title: 'Session $index',
            deletedAt: now,
            payload: const {},
          ),
        );
      }
      expect(await repository.list(), hasLength(LocalTrashRepository.maxItems));
      await expectLater(
        repository.moveToTrash(
          TrashItem(
            id: 'overflow',
            category: TrashItemCategory.session,
            originalId: 's',
            title: 'Overflow',
            deletedAt: now,
            payload: const {},
          ),
        ),
        throwsA(isA<DocumentTooLargeException>()),
      );

      await expectLater(
        repository.moveToTrash(
          TrashItem(
            id: 'item-0',
            category: TrashItemCategory.regex,
            originalId: 'r1',
            title: 'Regex again',
            deletedAt: now,
            payload: const {},
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        repository
            .permanentlyDelete('item-0')
            .then(
              (_) => repository.moveToTrash(
                TrashItem(
                  id: 'huge',
                  category: TrashItemCategory.session,
                  originalId: 's',
                  title: 'Huge',
                  deletedAt: now,
                  payload: {
                    'data': 'x' * (LocalTrashRepository.maxPayloadBytes + 1),
                  },
                ),
              ),
            ),
        throwsA(isA<DocumentTooLargeException>()),
      );
    },
  );

  test(
    'rejects corrupt documents and snapshots beyond the strict depth',
    () async {
      var deep = <String, Object?>{};
      for (var index = 0; index < 18; index++) {
        deep = {'nested': deep};
      }
      await expectLater(
        repository.moveToTrash(
          TrashItem(
            id: 'deep',
            category: TrashItemCategory.character,
            originalId: 'c1',
            title: 'Deep',
            deletedAt: now,
            payload: deep,
          ),
        ),
        throwsFormatException,
      );

      // 完成标记存在但索引文档损坏时，读取必须拒绝而不是跳过坏条目。
      store.seed(LocalTrashRepository.namespace, 'item:corrupt', {'version': 1});
      await expectLater(repository.list(), throwsFormatException);
    },
  );

  test('validates stable identifiers and titles in the domain model', () {
    expect(
      () => TrashItem(
        id: ' ',
        category: TrashItemCategory.session,
        originalId: 's',
        title: 'Title',
        deletedAt: now,
        payload: const {},
      ),
      throwsArgumentError,
    );
    expect(
      () => TrashItem(
        id: 'id',
        category: TrashItemCategory.session,
        originalId: 's',
        title: 'Title',
        deletedAt: now,
        payload: {'notJson': DateTime.utc(2026)},
      ),
      throwsArgumentError,
    );
  });
}
