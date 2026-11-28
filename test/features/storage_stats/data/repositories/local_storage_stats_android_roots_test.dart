// 复现 Android 应用命名空间的系统别名、扫描竞态，并验证清理安全边界。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/storage_stats/data/repositories/local_storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory fixture;
  late Directory documents;
  late Directory support;
  late Directory cache;
  late String alias;
  late String canonical;
  late String platformDocuments;
  late String platformSupport;
  late String platformCache;

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('nyx-storage-android-');
    canonical = '${fixture.path}/data/data';
    alias = '${fixture.path}/data/user/0';
    final app = '$canonical/app.nyx.nyx';
    documents = Directory('$app/app_flutter')..createSync(recursive: true);
    support = Directory('$app/files')..createSync();
    cache = Directory('$app/cache')..createSync();
    platformDocuments = '$alias/app.nyx.nyx/app_flutter';
    platformSupport = '$alias/app.nyx.nyx/files';
    platformCache = '$alias/app.nyx.nyx/cache';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'getApplicationDocumentsDirectory' => platformDocuments,
            'getApplicationSupportDirectory' => platformSupport,
            'getTemporaryDirectory' => platformCache,
            _ => throw StateError('Unexpected path provider call: ${call.method}'),
          };
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    // The fixture uses virtual links, so cleanup cannot cross a real link.
    await fixture.delete(recursive: true);
  });

  LocalStorageStatsRepository injected() => LocalStorageStatsRepository(
    documentsDirectory: () async => documents,
    supportDirectory: () async => support,
    cacheDirectory: () async => cache,
  );

  _StorageIo platformIo() => _StorageIo(alias: alias, canonical: canonical);

  test('scans the actual Android layout through the OS-owned alias', () async {
    final session = _file('${documents.path}/chat-sessions-v1/one.json', 'chat');
    _file('${support.path}/plugins-v1/native/package.json', 'plugin');
    _file('${cache.path}/WebView/Default/HTTP Cache/Cache_Data/data_0', 'cache');
    final io = platformIo();
    await IOOverrides.runWithIOOverrides(() async {
      final repository = LocalStorageStatsRepository();
      final snapshot = await repository.scan();
      expect(snapshot.forCategory(StorageCategory.sessions).byteCount, 4);
      expect(snapshot.forCategory(StorageCategory.plugins).byteCount, 6);
      expect(snapshot.forCategory(StorageCategory.temporaryCache).byteCount, 5);
      expect(await repository.clearTemporaryCache(), 5);
      expect(await session.readAsString(), 'chat');
    }, io);
    expect(io.followedAlias, isTrue);
  });

  test('injected paths do not inherit trust from path_provider', () async {
    final keep = _file('${cache.path}/keep', 'keep');
    await IOOverrides.runWithIOOverrides(() async {
      final repository = LocalStorageStatsRepository(
        documentsDirectory: () async => Directory(platformDocuments),
        supportDirectory: () async => Directory(platformSupport),
        cacheDirectory: () async => Directory(platformCache),
      );
      await expectLater(repository.scan(), throwsA(isA<FileSystemException>()));
      await expectLater(
        repository.clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
    }, platformIo());
    expect(await keep.readAsString(), 'keep');
  });

  test('rejects links at the platform root and application container', () async {
    final keep = _file('${cache.path}/keep', 'keep');
    for (final linkedPath in [platformCache, '$alias/app.nyx.nyx']) {
      final io = platformIo()..links.add(_key(linkedPath));
      await IOOverrides.runWithIOOverrides(() async {
        final repository = LocalStorageStatsRepository();
        await expectLater(repository.scan(), throwsA(isA<FileSystemException>()));
        await expectLater(
          repository.clearTemporaryCache(),
          throwsA(isA<FileSystemException>()),
        );
      }, io);
    }
    expect(await keep.readAsString(), 'keep');
  });

  test('canonical overlap across two OS spellings still blocks deletion', () async {
    final keep = _file('${documents.path}/keep', 'keep');
    platformCache = documents.path;
    await IOOverrides.runWithIOOverrides(() async {
      final repository = LocalStorageStatsRepository();
      await expectLater(repository.scan(), throwsA(isA<FileSystemException>()));
      await expectLater(
        repository.clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
    }, platformIo());
    expect(await keep.readAsString(), 'keep');
  });

  test('links under canonical cache remain uncounted and untouched', () async {
    final keep = _file('${cache.path}/linked/keep', 'keep');
    _file('${cache.path}/regular', 'tmp');
    final io = platformIo()..links.add(_key(keep.parent.path));
    await IOOverrides.runWithIOOverrides(() async {
      final repository = LocalStorageStatsRepository();
      expect((await repository.scan()).clearableCacheBytes, 3);
      expect(await repository.clearTemporaryCache(), 3);
    }, io);
    expect(await keep.readAsString(), 'keep');
  });

  test('a cache file disappearing after type lookup does not abort scan', () async {
    final transient = _file('${cache.path}/WebView/Cache_Data/transient', 'gone');
    _file('${cache.path}/stable', 'keep');
    final io = _StorageIo()
      ..afterType = (path, type) async {
        if (_key(path) == _key(transient.path) &&
            type == FileSystemEntityType.file) {
          await transient.delete();
        }
      };
    await IOOverrides.runWithIOOverrides(() async {
      final snapshot = await injected().scan();
      expect(snapshot.forCategory(StorageCategory.temporaryCache).fileCount, 1);
      expect(snapshot.forCategory(StorageCategory.temporaryCache).byteCount, 4);
    }, io);
    expect(await transient.exists(), isFalse);
  });

  test('a root sidecar disappearing after type lookup is omitted', () async {
    final transient = _file(
      '${documents.path}/nyx-chat-bookmarks-v1-one.json',
      'gone',
    );
    _file('${documents.path}/chat-sessions-v1/one.json', 'keep');
    final io = _StorageIo()
      ..afterType = (path, type) async {
        if (_key(path) == _key(transient.path) &&
            type == FileSystemEntityType.file) {
          await transient.delete();
        }
      };
    await IOOverrides.runWithIOOverrides(() async {
      expect(
        (await injected().scan()).forCategory(StorageCategory.sessions).byteCount,
        4,
      );
    }, io);
  });

  test('a subtree disappearing before list does not abort sibling scans', () async {
    final transient = Directory('${cache.path}/WebView/transient')
      ..createSync(recursive: true);
    _file('${cache.path}/stable', 'keep');
    final io = _StorageIo()
      ..beforeList = (path) async {
        if (_key(path) == _key(transient.path)) await transient.delete();
      };
    await IOOverrides.runWithIOOverrides(() async {
      expect((await injected().scan()).clearableCacheBytes, 4);
    }, io);
    expect(await transient.exists(), isFalse);
  });

  test('ENOENT during a listing stream preserves earlier totals', () async {
    final webView = Directory('${cache.path}/WebView')..createSync();
    _file('${webView.path}/stable', 'keep');
    final io = _StorageIo()
      ..afterList = (path) async {
        if (_key(path) == _key(webView.path)) {
          throw FileSystemException(
            'Directory disappeared',
            path,
            const OSError('ENOENT', 2),
          );
        }
      };
    await IOOverrides.runWithIOOverrides(() async {
      expect((await injected().scan()).clearableCacheBytes, 4);
    }, io);
  });

  test('losing the application cache root during list still fails', () async {
    final io = _StorageIo()
      ..beforeList = (path) async {
        if (_key(path) == _key(cache.path)) await cache.delete();
      };
    await IOOverrides.runWithIOOverrides(() async {
      await expectLater(injected().scan(), throwsA(isA<FileSystemException>()));
    }, io);
  });

  test('permission and I/O failures during scan are not treated as absence', () async {
    final file = _file('${cache.path}/WebView/entry', 'keep');
    for (final code in [5, 13, 20, 40]) {
      final error = FileSystemException(
        'Not ENOENT',
        file.path,
        OSError('failure', code),
      );
      final io = _StorageIo()
        ..afterType = (path, type) async {
          if (_key(path) == _key(file.path)) throw error;
        };
      await IOOverrides.runWithIOOverrides(() async {
        await expectLater(injected().scan(), throwsA(same(error)));
      }, io);
    }
  });

  test('ENOENT in root validation or deletion still fails', () async {
    final transient = _file('${cache.path}/transient', 'gone');
    final rootError = FileSystemException(
      'Root disappeared',
      cache.path,
      const OSError('ENOENT', 2),
    );
    final rootIo = _StorageIo()
      ..beforeResolve = (path) async {
        if (_key(path) == _key(cache.path)) throw rootError;
      };
    await IOOverrides.runWithIOOverrides(() async {
      await expectLater(injected().scan(), throwsA(same(rootError)));
      await expectLater(
        injected().clearTemporaryCache(),
        throwsA(same(rootError)),
      );
    }, rootIo);
    final deletingIo = _StorageIo()
      ..afterType = (path, type) async {
        if (_key(path) == _key(transient.path) &&
            type == FileSystemEntityType.file) {
          await transient.delete();
        }
      };
    await IOOverrides.runWithIOOverrides(() async {
      await expectLater(
        injected().clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
    }, deletingIo);
  });

  test('filesystem roots and normalized overlaps are still refused', () async {
    final keep = _file('${documents.path}/keep', 'keep');
    for (final unsafe in [
      Directory(fixture.absolute.uri.resolve('/').toFilePath()),
      Directory('${cache.path}/../app_flutter'),
    ]) {
      final repository = LocalStorageStatsRepository(
        documentsDirectory: () async => documents,
        supportDirectory: () async => support,
        cacheDirectory: () async => unsafe,
      );
      await expectLater(repository.scan(), throwsA(isA<FileSystemException>()));
      await expectLater(
        repository.clearTemporaryCache(),
        throwsA(isA<FileSystemException>()),
      );
    }
    expect(await keep.readAsString(), 'keep');
  });

  test('traversal depth remains bounded for scan and deletion', () async {
    var nested = cache;
    for (
      var depth = 0;
      depth <= LocalStorageStatsRepository.maxTraversalDepth;
      depth++
    ) {
      nested = Directory('${nested.path}/d')..createSync();
    }
    final keep = _file('${nested.path}/keep', 'keep');
    await expectLater(injected().scan(), throwsA(isA<FileSystemException>()));
    await expectLater(
      injected().clearTemporaryCache(),
      throwsA(isA<FileSystemException>()),
    );
    expect(await keep.readAsString(), 'keep');
  });
}

File _file(String path, String text) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  return file..writeAsStringSync(text);
}

String _key(String path) {
  final absolute = File(path).absolute.path.replaceAll('\\', '/');
  return Platform.isWindows ? absolute.toLowerCase() : absolute;
}

// Virtualize the OS alias so the Android regression also runs on Windows without
// symlink privileges. All contents and disappearance operations use real files.
final class _StorageIo extends IOOverrides {
  _StorageIo({this.alias, this.canonical});

  final String? alias;
  final String? canonical;
  final links = <String>{};
  bool followedAlias = false;
  Future<void> Function(String, FileSystemEntityType)? afterType;
  Future<void> Function(String)? beforeResolve;
  Future<void> Function(String)? beforeList;
  Future<void> Function(String)? afterList;

  String _mapped(String path) {
    final source = alias;
    if (source == null) return path;
    final key = _key(path);
    final aliasKey = _key(source);
    if (key == aliasKey || key.startsWith('$aliasKey/')) {
      return '$canonical${path.substring(source.length)}';
    }
    return path;
  }

  @override
  Directory createDirectory(String path) => _TestDirectory(
    this,
    super.createDirectory(path),
    super.createDirectory(_mapped(path)),
  );

  @override
  Future<FileSystemEntityType> fseGetType(String path, bool followLinks) async {
    if (!followLinks &&
        (links.contains(_key(path)) ||
            (alias != null && _key(path) == _key(alias!)))) {
      return FileSystemEntityType.link;
    }
    final type = await super.fseGetType(_mapped(path), followLinks);
    await afterType?.call(path, type);
    return type;
  }
}

final class _TestDirectory implements Directory {
  _TestDirectory(this.io, this.logical, this.backing);

  final _StorageIo io;
  final Directory logical;
  final Directory backing;

  @override
  String get path => logical.path;
  @override
  Uri get uri => logical.uri;
  @override
  Directory get absolute => io.createDirectory(logical.absolute.path);
  @override
  Directory get parent => io.createDirectory(logical.parent.path);

  @override
  Future<String> resolveSymbolicLinks() async {
    await io.beforeResolve?.call(path);
    if (_key(path) != _key(backing.path)) io.followedAlias = true;
    return backing.resolveSymbolicLinks();
  }

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    expect(recursive, isFalse);
    expect(followLinks, isFalse);
    await io.beforeList?.call(path);
    yield* backing.list(recursive: recursive, followLinks: followLinks);
    await io.afterList?.call(path);
  }

  @override
  Future<Directory> delete({bool recursive = false}) async {
    expect(recursive, isFalse);
    await backing.delete(recursive: recursive);
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
