// 验证本地回收站五类往返、快照冻结、自动过期、并发取出和容量边界。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';

void main() {
  late Directory root;
  late DateTime now;
  late LocalTrashRepository repository;

  AtomicDocumentFile document() => AtomicDocumentFile(
    fileName: 'trash.json',
    maxBytes: LocalTrashRepository.maxBytes,
    documentsDirectory: () async => root,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-trash-');
    now = DateTime.utc(2026, 11, 26, 12);
    repository = LocalTrashRepository(document: document(), clock: () => now);
  });

  tearDown(() async {
    await AtomicDocumentFile.drainWrites();
    await root.delete(recursive: true);
  });

  test('restoration keeps the snapshot until success and serializes retries', () async {
    final item = TrashItem(id: 'restore', category: TrashItemCategory.session,
      originalId: 's1', title: '恢复测试', deletedAt: now, payload: {'version': 1});
    await repository.moveToTrash(item);
    final file = File('${root.path}/trash.json');
    final before = await file.readAsBytes();
    expect(await repository.restore(item.id, (_) async => false), isFalse);
    expect(await file.readAsBytes(), before);
    await expectLater(repository.restore(item.id, (_) async {
      throw const FormatException('Invalid snapshot');
    }), throwsFormatException);
    expect(await file.readAsBytes(), before);

    var calls = 0;
    final second = LocalTrashRepository(document: document(), clock: () => now);
    Future<bool> restore(TrashItem snapshot) async {
      calls++;
      expect(snapshot.payload, {'version': 1});
      // The durable snapshot remains available throughout target restoration.
      expect(await file.readAsBytes(), before);
      return true;
    }
    final result = await Future.wait([
      repository.restore(item.id, restore), second.restore(item.id, restore),
    ]);
    expect(result, [true, false]);
    expect(calls, 1);
    expect(await repository.takeForRestore(item.id), isNull);
    expect(await repository.permanentlyDelete(item.id), isFalse);
  });

  test('permanent deletion is idempotent across concurrent repositories', () async {
    await repository.moveToTrash(TrashItem(id: 'delete', category: TrashItemCategory.character,
      originalId: 'c1', title: '删除测试', deletedAt: now, payload: {}));
    final second = LocalTrashRepository(document: document(), clock: () => now);
    final result = await Future.wait([
      repository.permanentlyDelete('delete'), second.permanentlyDelete('delete'),
    ]);
    expect(result, [true, false]);
    expect(await repository.list(), isEmpty);
    expect(await repository.permanentlyDelete('delete'), isFalse);
  });

  test('corrupt storage is never overwritten by restore or delete', () async {
    final file = File('${root.path}/trash.json');
    const corrupt = '{"version":1,"items":[';
    await file.writeAsString(corrupt);
    var calls = 0;
    await expectLater(repository.restore('id', (_) async { calls++; return true; }), throwsFormatException);
    await expectLater(repository.permanentlyDelete('id'), throwsFormatException);
    await expectLater(repository.cleanExpired(), throwsFormatException);
    expect(calls, 0);
    expect(await file.readAsString(), corrupt);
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

      final restarted = LocalTrashRepository(
        document: document(),
        clock: () => now,
      );
      expect(await restarted.list(), hasLength(4));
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
      final raw = jsonDecode(
        await File('${root.path}/trash.json').readAsString(),
      ) as Map<String, dynamic>;
      expect(raw['items'], isEmpty);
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
    final second = LocalTrashRepository(document: document(), clock: () => now);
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
      File('${root.path}/trash.json').writeAsStringSync('{"version":1}');
      await expectLater(repository.list(), throwsFormatException);

      var deep = <String, Object?>{};
      for (var index = 0; index < 18; index++) {
        deep = {'nested': deep};
      }
      final deepItem = TrashItem(
        id: 'deep',
        category: TrashItemCategory.character,
        originalId: 'c1',
        title: 'Deep',
        deletedAt: now,
        payload: deep,
      );
      File('${root.path}/trash.json').writeAsStringSync(
        jsonEncode({
          'version': 1,
          'items': [
            {
              'id': deepItem.id,
              'category': deepItem.category.name,
              'originalId': deepItem.originalId,
              'title': deepItem.title,
              'deletedAt': deepItem.deletedAt.toIso8601String(),
              'payload': deepItem.payload,
            },
          ],
        }),
      );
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
