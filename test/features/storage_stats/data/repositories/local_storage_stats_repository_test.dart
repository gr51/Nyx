// 验证全部存储分类扫描、缓存目录隔离、符号链接拒绝和用户数据保护。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/storage_stats/data/repositories/local_storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';

void main() {
  late Directory root;
  late Directory documents;
  late Directory support;
  late Directory cache;
  late LocalStorageStatsRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-storage-');
    documents = Directory('${root.path}/documents')..createSync();
    support = Directory('${root.path}/support')..createSync();
    cache = Directory('${root.path}/cache')..createSync();
    repository = _repository(
      documents: documents,
      support: support,
      cache: cache,
    );
  });

  tearDown(() async {
    await _removeTree(root);
  });

  test('scans every category without double-counting sidecars', () async {
    final sessions = Directory('${documents.path}/chat-sessions-v1')
      ..createSync();
    _file('${sessions.path}/session.json', 'abc');
    _file('${documents.path}/chat-history-organization-v1.json', 'hist');
    _file('${documents.path}/nyx-chat-bookmarks-v1-session-one.json', 'bookm');
    _file('${documents.path}/unrelated.json', 'ignored-user-document');

    final characters = Directory('${documents.path}/characters-v1')
      ..createSync();
    _file('${characters.path}/card.json', 'ca');
    _file('${characters.path}/portrait.png', 'por');
    _file('${documents.path}/nyx-character-organization.json', 'orga');
    _file('${documents.path}/chat-resource-catalog.json', 'resou');
    _file('${documents.path}/nyx-appearance.json', 'ap');
    _file('${documents.path}/nyx-background-image.json', 'bg');
    _file('${documents.path}/nyx-trash-v1.json', 'tr');

    final pluginStates = Directory('${documents.path}/plugin-session-state-v1')
      ..createSync();
    _file('${pluginStates.path}/state.json', 'sta');
    final backgrounds = Directory('${support.path}/background-images-v1')
      ..createSync();
    _file('${backgrounds.path}/background.png', 'image');
    final plugins = Directory('${support.path}/plugins-v1')..createSync();
    _file('${plugins.path}/plugin.dat', 'plug');

    final nestedCache = Directory('${cache.path}/nested')..createSync();
    _file('${cache.path}/loose.tmp', 'cache');
    _file('${nestedCache.path}/nested.tmp', 'nn');

    final snapshot = await repository.scan();
    _expectUsage(snapshot, StorageCategory.sessions, files: 3, bytes: 12);
    _expectUsage(
      snapshot,
      StorageCategory.charactersAndAvatars,
      files: 3,
      bytes: 9,
    );
    _expectUsage(snapshot, StorageCategory.resourceCatalog, files: 1, bytes: 5);
    _expectUsage(
      snapshot,
      StorageCategory.appearanceBackgrounds,
      files: 3,
      bytes: 9,
    );
    _expectUsage(snapshot, StorageCategory.plugins, files: 2, bytes: 7);
    _expectUsage(snapshot, StorageCategory.trash, files: 1, bytes: 2);
    _expectUsage(snapshot, StorageCategory.temporaryCache, files: 2, bytes: 7);
    expect(snapshot.totalFiles, 15);
    expect(snapshot.totalBytes, 51);
  });

  test('counts registered sidecars and the shared SQLite files exactly once', () async {
    final registered = <StorageCategory, Map<String, String>>{
      StorageCategory.sessions: {
        '${documents.path}/nyx-memory-settings-v1.json': 'settings',
        '${documents.path}/nyx-session-memory-v1-session-one.json': 'memory',
        '${documents.path}/global-variables-v1.json': 'vars',
      },
      StorageCategory.charactersAndAvatars: {
        '${documents.path}/nyx-personas.json': 'persona',
        '${documents.path}/nyx-test-characters-v1/example/card.json': 'debug',
      },
      StorageCategory.appearanceBackgrounds: {
        '${support.path}/nyx-custom-bubble-v1.css': 'css',
      },
      StorageCategory.database: {
        '${documents.path}/nyx.sqlite': 'db',
        '${documents.path}/nyx.sqlite-wal': 'wal',
        '${documents.path}/nyx.sqlite-shm': 'shm',
        '${documents.path}/nyx.sqlite-journal': 'journal',
      },
      StorageCategory.applicationState: {
        '${documents.path}/nyx-usage-v1.json': 'usage',
        '${documents.path}/app-state-v1/onboarding-completed': 'onboarding',
        '${documents.path}/app-state-v1/card-view-authorizations.json':
            'authorization',
      },
    };
    for (final entries in registered.values) {
      for (final entry in entries.entries) {
        _file(entry.key, entry.value);
      }
    }
    _file('${documents.path}/nyx.sqlite-backup', 'unregistered database copy');
    _file('${documents.path}/global-variables-v1.pending', 'uncommitted');
    _file('${documents.path}/nyx-session-memory-v1-invalid%name.json', 'ignored');
    _file('${support.path}/unrelated.css', 'unregistered');

    final snapshot = await repository.scan();
    for (final category in StorageCategory.values) {
      final entries = registered[category] ?? const <String, String>{};
      _expectUsage(
        snapshot,
        category,
        files: entries.length,
        bytes: entries.values.fold(0, (sum, value) => sum + value.length),
      );
    }
    _expectUsage(snapshot, StorageCategory.database, files: 4, bytes: 15);
    expect(snapshot.totalFiles, 13);
    expect(snapshot.totalBytes, 76);
  });

  for (final missingDocuments in [false, true]) {
    test('scans remaining areas when ${missingDocuments ? 'documents' : 'support'} is absent', () async {
      _file('${documents.path}/nyx-appearance.json', 'ap');
      _file('${documents.path}/nyx-background-image.json', 'bg');
      _file('${documents.path}/plugin-session-state-v1/state.json', 'state');
      _file('${support.path}/background-images-v1/background.png', 'image');
      _file('${support.path}/nyx-custom-bubble-v1.css', 'css');
      _file('${support.path}/plugins-v1/plugin/file', 'plugin');
      final partial = _repository(
        documents: missingDocuments
            ? Directory('${root.path}/missing-documents')
            : documents,
        support: missingDocuments
            ? support
            : Directory('${root.path}/missing-support'),
        cache: cache,
      );

      final snapshot = await partial.scan();
      _expectUsage(
        snapshot,
        StorageCategory.appearanceBackgrounds,
        files: 2,
        bytes: missingDocuments ? 8 : 4,
      );
      _expectUsage(
        snapshot,
        StorageCategory.plugins,
        files: 1,
        bytes: missingDocuments ? 6 : 5,
      );
      expect(snapshot.totalFiles, 3);
      expect(snapshot.totalBytes, missingDocuments ? 14 : 9);
    });
  }

  test('does not recurse into directories impersonating registered files', () async {
    for (final path in [
      '${documents.path}/nyx.sqlite',
      '${documents.path}/nyx-personas.json',
      '${documents.path}/global-variables-v1.json',
      '${documents.path}/nyx-memory-settings-v1.json',
      '${support.path}/nyx-custom-bubble-v1.css',
    ]) {
      _file('$path/hidden.bin', 'not a registered file');
    }

    final snapshot = await repository.scan();
    expect(snapshot.totalFiles, 0);
    expect(snapshot.totalBytes, 0);
  });

  test(
    'clears only cache contents and preserves every user-data root',
    () async {
      final userData = _file('${documents.path}/keep.json', 'data');
      final portrait = _file(
        '${documents.path}/characters-v1/card/portrait.png',
        'portrait',
      );
      final plugin = _file('${support.path}/plugins-v1/keep.dat', 'plugin');
      final nested = Directory('${cache.path}/nested')..createSync();
      _file('${nested.path}/temp', 'tmp');
      _file('${cache.path}/loose', 'x');
      final empty = Directory('${cache.path}/empty')..createSync();

      expect(await repository.clearTemporaryCache(), 4);
      expect(await userData.exists(), isTrue);
      expect(await portrait.exists(), isTrue);
      expect(await plugin.exists(), isTrue);
      expect(await nested.exists(), isFalse);
      expect(await empty.exists(), isFalse);
      expect(await File('${cache.path}/loose').exists(), isFalse);
      expect(await cache.exists(), isTrue);
    },
  );

  test(
    'ignores links during scan and clear, leaving their targets untouched',
    () async {
      final outside = Directory('${root.path}/outside')..createSync();
      final outsideFile = _file('${outside.path}/keep.bin', 'do-not-touch');
      final userData = _file('${documents.path}/keep-user.json', 'user');
      final cacheFile = _file('${cache.path}/safe.tmp', 'cache');
      final typeLink = Link('${cache.path}/type-link');
      final documentLink = Link('${cache.path}/document-link');

      try {
        await typeLink.create(outside.path);
      } on FileSystemException {
        return;
      }
      try {
        await documentLink.create(documents.path);
      } on FileSystemException {
        await typeLink.delete();
        return;
      }

      final snapshot = await repository.scan();
      _expectUsage(
        snapshot,
        StorageCategory.temporaryCache,
        files: 1,
        bytes: 5,
      );
      expect(await repository.clearTemporaryCache(), 5);
      expect(await outsideFile.exists(), isTrue);
      expect(await userData.exists(), isTrue);
      expect(await cacheFile.exists(), isFalse);
      expect(await typeLink.exists(), isTrue);
      expect(await documentLink.exists(), isTrue);

      await typeLink.delete();
      await documentLink.delete();
    },
  );

  test('rejects a cache root reached through a linked ancestor', () async {
    final realParent = Directory('${root.path}/real-parent')..createSync();
    final realCache = Directory('${realParent.path}/cache')..createSync();
    _file('${realCache.path}/temp', 'x');
    final alias = Link('${root.path}/alias-parent');
    try {
      await alias.create(realParent.path);
    } on FileSystemException {
      return;
    }
    addTearDown(() async {
      if (await alias.exists()) await alias.delete();
    });
    final linkedRepository = _repository(
      documents: documents,
      support: support,
      cache: Directory('${alias.path}/cache'),
    );

    await expectLater(
      linkedRepository.scan(),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(
      linkedRepository.clearTemporaryCache(),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File('${realCache.path}/temp').exists(), isTrue);
  });

  test(
    'refuses cache roots that overlap user data and deletes nothing',
    () async {
      final keep = _file('${documents.path}/keep.json', 'keep');
      final overlapping = _repository(
        documents: documents,
        support: support,
        cache: documents,
      );
      await expectLater(
        overlapping.clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
      expect(await keep.exists(), isTrue);

      final nestedCache = Directory('${documents.path}/nested-cache')
        ..createSync();
      final cached = _file(
        '${nestedCache.path}/keep-even-in-cache.json',
        'keep',
      );
      final descendant = _repository(
        documents: documents,
        support: support,
        cache: nestedCache,
      );
      await expectLater(
        descendant.clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
      expect(await keep.exists(), isTrue);
      expect(await cached.exists(), isTrue);
    },
  );

  test(
    'returns zero usage and a zero-byte clear when roots are absent',
    () async {
      final missing = Directory('${root.path}/missing');
      final absent = _repository(
        documents: Directory('${missing.path}/documents'),
        support: Directory('${missing.path}/support'),
        cache: Directory('${missing.path}/cache'),
      );
      final snapshot = await absent.scan();
      for (final category in StorageCategory.values) {
        _expectUsage(snapshot, category, files: 0, bytes: 0);
      }
      expect(await absent.clearTemporaryCache(), 0);
    },
  );

  test('keeps persistent user data and clears only temporary cache files', () async {
    final persistent = [
      _file('${documents.path}/nyx.sqlite', 'sessions-tables-rules'),
      _file('${documents.path}/chat-sessions-v1/session.json', 'session'),
      _file('${documents.path}/chat-resource-catalog.json', 'rules'),
      _file('${support.path}/tables/keep.json', 'tables'),
      _file('${support.path}/rules/keep.json', 'rules'),
    ];
    _file('${cache.path}/temporary.bin', 'temp');
    final snapshot = await repository.scan();
    _expectUsage(snapshot, StorageCategory.temporaryCache, files: 1, bytes: 4);
    expect(snapshot.clearableCacheBytes, 4);
    expect(snapshot.clearableCacheFiles, 1);
    expect(await repository.clearTemporaryCache(), snapshot.clearableCacheBytes);
    final after = await repository.scan();
    _expectUsage(after, StorageCategory.temporaryCache, files: 0, bytes: 0);
    expect(after.totalBytes, snapshot.totalBytes - snapshot.clearableCacheBytes);
    for (final file in persistent) { expect(await file.exists(), isTrue); }
    expect(await repository.clearTemporaryCache(), 0);
  });
}

LocalStorageStatsRepository _repository({
  required Directory documents,
  required Directory support,
  required Directory cache,
}) => LocalStorageStatsRepository(
  documentsDirectory: () async => documents,
  supportDirectory: () async => support,
  cacheDirectory: () async => cache,
);

File _file(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  return file;
}

void _expectUsage(
  StorageUsageSnapshot snapshot,
  StorageCategory category, {
  required int files,
  required int bytes,
}) {
  final usage = snapshot.forCategory(category);
  expect(usage.fileCount, files, reason: '${category.name} file count');
  expect(usage.byteCount, bytes, reason: '${category.name} byte count');
}

Future<void> _removeTree(Directory directory) async {
  if (!await directory.exists()) return;
  await for (final child in directory.list(followLinks: false)) {
    if (await FileSystemEntity.isLink(child.path)) {
      await Link(child.path).delete();
    } else if (await FileSystemEntity.isDirectory(child.path)) {
      await _removeTree(Directory(child.path));
    } else if (await FileSystemEntity.isFile(child.path)) {
      await File(child.path).delete();
    }
  }
  await directory.delete();
}
