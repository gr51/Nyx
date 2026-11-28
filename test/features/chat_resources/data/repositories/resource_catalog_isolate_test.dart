// 验证大目录隔离计算、不可变快照传递、注入存储、串行写入和发布前精确字节保护。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_file_store.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_work.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_context.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

import '../services/resource_catalog_migration_fixture.dart';

Matcher _issue(ResourceCatalogIssue issue) => throwsA(
  isA<ResourceCatalogException>().having((e) => e.issue, 'issue', issue),
);

Uint8List _padded(String json) => Uint8List.fromList([
  ...utf8.encode(json),
  ...List.filled(resourceCatalogInlineBytes, 0x20),
]);

Future<SendPort> _workIsolate(int size) =>
    runResourceCatalogWork(size, () => Isolate.current.controlPort);

// No file IO in these measurements: a synchronous codec would prevent every
// timer tick until completion. These are host timings, not frame budgets.
Future<T> _responsive<T>(String label, Future<T> Function() work) async {
  var ticks = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) => ticks++);
  final watch = Stopwatch()..start();
  try {
    return await work();
  } finally {
    timer.cancel();
    watch.stop();
    // ignore: avoid_print
    print('$label: ${watch.elapsedMilliseconds} ms, $ticks event-loop ticks');
    expect(ticks, greaterThan(0), reason: '$label must yield during CPU work');
  }
}

/// Deliberately unsendable: workers must not capture the store or repository.
class _ObservedStore extends ResourceCatalogFileStore {
  final port = ReceivePort();
  int reads = 0;
  int publications = 0;
  Future<void> Function(Directory)? onValidationRead;
  Future<void> Function()? beforePublish;

  @override
  Future<Uint8List?> read(Directory directory) async {
    reads++;
    if (reads == 2) await onValidationRead?.call(directory);
    return super.read(directory);
  }

  @override
  Future<void> publish(
    Directory directory,
    Uint8List? expectedBytes,
    Uint8List nextBytes,
  ) async {
    publications++;
    await beforePublish?.call();
    await super.publish(directory, expectedBytes, nextBytes);
  }
}

class _Trash implements TrashRepository {
  TrashItem? saved;
  bool fail = false;

  @override
  Future<TrashItem> moveToTrash(TrashItem item) async {
    if (fail) throw const FileSystemException('test failure');
    saved = item;
    return item;
  }

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) async => [];
  @override
  Future<TrashItem?> takeForRestore(String id) async => null;
  @override
  Future<bool> permanentlyDelete(String id) async => false;
  @override
  Future<int> cleanExpired({DateTime? now}) async => 0;
}

void main() {
  late Directory directory;
  late ResourceCatalogSnapshot large;
  late Uint8List original;
  final stores = <_ObservedStore>[];

  File catalog() =>
      File.fromUri(directory.uri.resolve(ResourceCatalogFileStore.fileName));
  _ObservedStore store() {
    final value = _ObservedStore();
    stores.add(value);
    return value;
  }

  LocalResourceCatalogRepository open([ResourceCatalogFileStore? fileStore]) =>
      LocalResourceCatalogRepository(
        directoryProvider: () async => directory,
        fileStore: fileStore ?? const ResourceCatalogFileStore(),
      );

  setUpAll(() {
    final legacy = ResourceCatalogMapper.decode(
      utf8.encode(jsonEncode(syntheticMixedLegacyCatalog(9))),
    );
    final book = importStWorldbook(
      utf8.encode(
        jsonEncode({
          'name': 'existing-source',
          'future': 'opaque'.padRight(256 * 1024, 'x'),
          'entries': [
            for (var i = 0; i < 32; i++)
              {
                'key': ['key-$i'],
                'content': 'content-$i'.padRight(8192, 'x'),
              },
          ],
        }),
      ),
      name: 'existing-source',
      id: 'existing-large',
    ).withRevision(legacy.revision);
    large = ResourceCatalogSnapshot(
      revision: legacy.revision,
      defaultPresetId: legacy.defaultPresetId,
      presets: legacy.presets,
      worldbooks: [book, ...legacy.worldbooks],
      regexRules: legacy.regexRules,
      quickPhrases: legacy.quickPhrases,
    );
    original = ResourceCatalogMapper.encode(large);
    expect(original.length, greaterThan(resourceCatalogInlineBytes));
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-catalog-isolate-');
  });
  tearDown(() async {
    await LocalResourceCatalogRepository.drainWrites();
    for (final value in stores) {
      value.port.close();
    }
    stores.clear();
    await directory.delete(recursive: true);
  });

  test(
    'threshold keeps tiny work inline and boundary work in a worker',
    () async {
      final main = Isolate.current.controlPort;
      expect(await _workIsolate(resourceCatalogInlineBytes - 1), main);
      expect(await _workIsolate(resourceCatalogInlineBytes), isNot(main));
    },
  );

  test(
    'large decode/edit/CAS yield and transfer immutable domain models',
    () async {
      final decoded = await _responsive(
        'decode ${original.length} bytes',
        () => loadResourceCatalog(original),
      );
      expect(ResourceCatalogMapper.encode(decoded), original);
      expect(() => decoded.worldbooks.clear(), throwsUnsupportedError);
      expect(
        () => decoded.worldbooks.first.entries.clear(),
        throwsUnsupportedError,
      );
      expect(
        () => decoded.presets.first.prompts.clear(),
        throwsUnsupportedError,
      );

      final edit = ResourceCatalogEdit(
        ResourceCatalogEditKind.setDefault,
        expectedRevision: decoded.revision,
      );
      final result = await _responsive(
        'decode/validate/encode',
        () => editResourceCatalog(original, edit),
      );
      expect(result.current.revision, large.revision);
      expect(result.next.revision, large.revision + 1);
      expect(result.next.defaultPresetId, isNull);
      expect(ResourceCatalogMapper.encode(result.next), result.bytes);
      await _responsive(
        'CAS validation and exact equality',
        () => checkResourceCatalogPublication(
          original,
          Uint8List.fromList(original),
        ),
      );
    },
  );

  test(
    'large first append and create use draft size, with injectable IO',
    () async {
      final io = store();
      final repo = open(io);
      final draft = large.worldbooks.first.withRevision(0);
      final edit = ResourceCatalogEdit(
        ResourceCatalogEditKind.append,
        drafts: [draft],
      );
      expect(edit.inputSize, greaterThanOrEqualTo(resourceCatalogInlineBytes));
      final first = await repo.append([draft], expectedRevision: 0);
      expect(first.revision, 1);
      expect(io.publications, 1);
      expect(io.reads, 2);
      expect(
        await catalog().readAsBytes(),
        ResourceCatalogMapper.encode(first),
      );

      await catalog().delete();
      final created = await repo.create(draft);
      expect(created.worldbooks.single.source, draft.source);
      expect(created.worldbooks.single.entries, draft.entries);
      expect(io.publications, 2);
      expect(io.reads, 4);
    },
  );

  test(
    'loads/projected loads preserve bytes and observe external changes',
    () async {
      await catalog().writeAsBytes(original, flush: true);
      final io = store();
      final repo = open(io);
      expect(ResourceCatalogMapper.encode(await repo.load()), original);
      final view = await repo.loadForCharacter(characterId: 'role-b');
      expect(
        view.presets.single,
        selectStPresetCharacter(large.presets.single, characterId: 'role-b'),
      );
      expect(view.worldbooks, large.worldbooks);
      expect(await catalog().readAsBytes(), original);
      expect(io.publications, 0);

      final replacement = ResourceCatalogMapper.encode(
        ResourceCatalogSnapshot(
          revision: large.revision,
          presets: large.presets,
          worldbooks: large.worldbooks,
          regexRules: large.regexRules,
          quickPhrases: large.quickPhrases,
        ),
      );
      await catalog().writeAsBytes(replacement, flush: true);
      expect((await repo.load()).defaultPresetId, isNull);
      final corrupt = _padded('{"version":');
      await catalog().writeAsBytes(corrupt, flush: true);
      await expectLater(repo.load(), _issue(ResourceCatalogIssue.corrupt));
      await expectLater(
        repo.setDefaultPreset(null, expectedRevision: large.revision),
        _issue(ResourceCatalogIssue.corrupt),
      );
      expect(await catalog().readAsBytes(), corrupt);
    },
  );

  test('large legacy catalog stays byte-identical on read', () async {
    final bytes = _padded(jsonEncode(syntheticMixedLegacyCatalog(9)));
    await catalog().writeAsBytes(bytes, flush: true);
    final loaded = await open(store()).load();
    expect(
      loaded.presets.single.stSource?.document,
      syntheticLegacyV9PresetSource(),
    );
    expect(await catalog().readAsBytes(), bytes);
  });

  for (final issue in [
    ResourceCatalogIssue.corrupt,
    ResourceCatalogIssue.unsupported,
    ResourceCatalogIssue.conflict,
  ]) {
    test(
      'CAS reread rejects ${issue.name} and retains staged/original bytes',
      () async {
        await catalog().writeAsBytes(original, flush: true);
        final replacement = switch (issue) {
          ResourceCatalogIssue.corrupt => _padded('{"version":'),
          ResourceCatalogIssue.unsupported => _padded(
            '{"version":${ResourceCatalogMapper.version + 1}}',
          ),
          // Same document/revision/length, different exact bytes (JSON whitespace).
          _ => Uint8List.fromList([...original, 0x09]),
        };
        final before = issue == ResourceCatalogIssue.conflict
            ? Uint8List.fromList([...original, 0x20])
            : original;
        await catalog().writeAsBytes(before, flush: true);
        final io = store();
        io.onValidationRead = (_) async {
          final pending = await directory
              .list()
              .where((entry) => entry.path.endsWith('.tmp'))
              .toList();
          expect(pending, hasLength(1));
          await catalog().writeAsBytes(replacement, flush: true);
        };
        await expectLater(
          open(io).setDefaultPreset(null, expectedRevision: large.revision),
          _issue(issue),
        );
        expect(io.reads, 2);
        expect(io.publications, 1);
        expect(await catalog().readAsBytes(), replacement);
        final pending = await directory
            .list()
            .where((entry) => entry.path.endsWith('.tmp'))
            .toList();
        expect(pending, hasLength(1));
        expect(
          ResourceCatalogMapper.decode(
            await File(pending.single.path).readAsBytes(),
          ).revision,
          large.revision + 1,
        );
      },
    );
  }

  test(
    'large writer stays queued through worker and publication awaits',
    () async {
      await catalog().writeAsBytes(original, flush: true);
      final staged = Completer<void>();
      final release = Completer<void>();
      final firstStore = store(), secondStore = store();
      firstStore.beforePublish = () async {
        staged.complete();
        await release.future;
      };
      final first = open(firstStore)
          .setDefaultPreset(null, expectedRevision: large.revision);
      await staged.future;
      final second = open(secondStore)
          .setDefaultPreset(null, expectedRevision: large.revision);
      final rejected = expectLater(
        second,
        _issue(ResourceCatalogIssue.conflict),
      );
      try {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(secondStore.reads, 0);
      } finally {
        release.complete();
      }
      expect((await first).revision, large.revision + 1);
      await rejected;
      expect(secondStore.publications, 0);
      expect((await open().load()).revision, large.revision + 1);
    },
  );

  test(
    'large update/delete preserve revisions and trash uses stored data',
    () async {
      await catalog().writeAsBytes(original, flush: true);
      final io = store();
      final trash = _Trash();
      final repo = LocalResourceCatalogRepository(
        directoryProvider: () async => directory,
        fileStore: io,
        trashRepository: trash,
      );
      final updated = await repo.update(
        large.worldbooks.first.copyWith(name: 'updated'),
      );
      final stored = updated.worldbooks.first;
      expect(stored.revision, large.revision + 1);
      expect(stored.source, large.worldbooks.first.source);
      final bytes = await catalog().readAsBytes();
      final alteredDraft = stored.copyWith(name: 'unsaved', entries: []);
      trash.fail = true;
      await expectLater(
        repo.delete(alteredDraft),
        _issue(ResourceCatalogIssue.save),
      );
      expect(await catalog().readAsBytes(), bytes);
      expect(io.publications, 1);
      trash.fail = false;
      final deleted = await repo.delete(alteredDraft);
      expect(deleted.revision, large.revision + 2);
      expect(deleted.worldbooks, large.worldbooks.skip(1));
      expect(trash.saved?.title, 'updated');
      expect(
        (trash.saved?.payload['entries'] as List).length,
        stored.entries.length,
      );
      expect(
        (trash.saved?.payload['source'] as Map)['document'],
        stored.source?.document,
      );
      expect(io.publications, 2);
    },
  );

  test('worker validation keeps invalid and tooLarge failure types', () async {
    final source = large.worldbooks.first;
    await expectLater(
      editResourceCatalog(
        original,
        ResourceCatalogEdit(
          ResourceCatalogEditKind.create,
          resource: source.withRevision(0).copyWith(name: ''),
        ),
      ),
      _issue(ResourceCatalogIssue.invalid),
    );
    await expectLater(
      loadResourceCatalog(
        _padded('{"version":${ResourceCatalogMapper.version + 1}}'),
      ),
      _issue(ResourceCatalogIssue.unsupported),
    );
    await expectLater(
      editResourceCatalog(
        original,
        ResourceCatalogEdit(
          ResourceCatalogEditKind.update,
          resource: source.copyWith(
            entries: [source.entries.first.copyWith(content: 'x' * 32769)],
          ),
        ),
      ),
      _issue(ResourceCatalogIssue.tooLarge),
    );
  });
}
