// 安全扫描应用私有目录，并将缓存删除严格限制在不与用户数据重叠的缓存树。
import 'dart:io';
import 'dart:isolate';

import 'package:nyx/app/di/app_storage_registry.dart';
import 'package:nyx/core/storage/sqlite_document_schema.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/trash/data/repositories/local_trash_repository.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

typedef StorageDirectoryProvider = Future<Directory> Function();

final class LocalStorageStatsRepository implements StorageStatsRepository {
  LocalStorageStatsRepository({
    StorageDirectoryProvider? documentsDirectory,
    StorageDirectoryProvider? supportDirectory,
    StorageDirectoryProvider? cacheDirectory,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory,
       _platformDocuments = documentsDirectory == null,
       _platformSupport = supportDirectory == null,
       _platformCache = cacheDirectory == null;

  static const maxTraversalEntries = 200000;
  static const maxTraversalDepth = 64;

  final StorageDirectoryProvider _documentsDirectory;
  final StorageDirectoryProvider _supportDirectory;
  final StorageDirectoryProvider _cacheDirectory;
  final bool _platformDocuments;
  final bool _platformSupport;
  final bool _platformCache;

  @override
  Future<StorageUsageSnapshot> scan() async {
    final suppliedDocuments = await _documentsDirectory();
    final suppliedSupport = await _supportDirectory();
    final suppliedCache = await _cacheDirectory();
    _assertSafeRootLayout(
      documents: suppliedDocuments,
      support: suppliedSupport,
      cache: suppliedCache,
    );

    final documents = await _safeRoot(
      suppliedDocuments,
      platformRoot: _platformDocuments,
    );
    final support = await _safeRoot(
      suppliedSupport,
      platformRoot: _platformSupport,
    );
    final cache = await _safeRoot(suppliedCache, platformRoot: _platformCache);
    _assertSafeCanonicalLayout(
      documents: documents,
      support: support,
      cache: cache,
    );

    final budget = _TraversalBudget();
    final registry = await AppStorageRegistry.create(
      documents: documents,
      support: support,
      visitDocumentEntry: () => budget.visit(1),
    );
    final targets = <(int, String, int, bool)>[
      for (final registration in registry.storageAreas)
        (
          registration.category.index,
          registration.area.target.path,
          registration.area.isDirectory ? 1 : 0,
          false,
        ),
      if (cache != null) (StorageCategory.temporaryCache.index, cache.path, 2, true),
    ];
    final initialVisited = budget.visitedCount;
    final dbPath = documents == null
        ? null
        : '${documents.path}${Platform.pathSeparator}$sqliteDocumentFileName';
    final categoryCounts = await Isolate.run(
      () => _scanTargetsInIsolate(targets, initialVisited, dbPath),
    );
    return StorageUsageSnapshot([
      for (final category in StorageCategory.values)
        StorageUsage(
          category: category,
          fileCount: categoryCounts[category.index].$1,
          byteCount: categoryCounts[category.index].$2,
        ),
    ]);
  }

  @override
  Future<int> clearTemporaryCache() async {
    final suppliedDocuments = await _documentsDirectory();
    final suppliedSupport = await _supportDirectory();
    final suppliedCache = await _cacheDirectory();
    _assertSafeRootLayout(
      documents: suppliedDocuments,
      support: suppliedSupport,
      cache: suppliedCache,
    );

    final documents = await _safeRoot(
      suppliedDocuments,
      platformRoot: _platformDocuments,
    );
    final support = await _safeRoot(
      suppliedSupport,
      platformRoot: _platformSupport,
    );
    final cache = await _safeRoot(suppliedCache, platformRoot: _platformCache);
    _assertSafeCanonicalLayout(
      documents: documents,
      support: support,
      cache: cache,
    );
    final budget = _TraversalBudget();
    var bytes = 0;
    if (cache != null) {
      await for (final child in cache.list(followLinks: false)) {
        bytes += await _clearEntry(child, budget, depth: 1);
      }
    }
    return bytes;
  }

  static Future<Directory?> _safeRoot(
    Directory supplied, {
    bool platformRoot = false,
  }) async {
    final absolute = supplied.absolute;
    final type = await FileSystemEntity.type(absolute.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.directory) {
      throw FileSystemException(
        'Invalid application storage root',
        absolute.path,
      );
    }
    // path_provider is the authority for application roots. Android may expose
    // /data/user/0 -> /data/data only in the app's mount namespace. Validate
    // the root AND app container, then canonicalize OS-owned ancestry above
    // that boundary. Injected paths and all managed subtrees remain strict.
    await _rejectLinkedAncestry(
      absolute,
      boundary: platformRoot ? absolute.parent : null,
    );
    final resolved = Directory(await absolute.resolveSymbolicLinks());
    final resolvedType = await FileSystemEntity.type(
      resolved.path,
      followLinks: false,
    );
    if (_isFileSystemRoot(_comparablePath(resolved.path)) ||
        resolvedType != FileSystemEntityType.directory) {
      throw FileSystemException(
        'Invalid application storage root',
        resolved.path,
      );
    }
    return resolved;
  }

  static Future<void> _rejectLinkedAncestry(
    Directory directory, {
    Directory? boundary,
  }) async {
    var current = directory.absolute;
    while (true) {
      final type = await FileSystemEntity.type(
        current.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.link) {
        throw FileSystemException(
          'Application storage root crosses a symbolic link',
          current.path,
        );
      }
      if (type != FileSystemEntityType.directory) {
        if (type == FileSystemEntityType.notFound) {
          // Preserve the OS error (ENOENT versus access/I/O failure).
          await current.resolveSymbolicLinks();
        }
        throw FileSystemException(
          'Invalid application storage root',
          current.path,
        );
      }
      if (boundary != null &&
          _comparablePath(current.path) == _comparablePath(boundary.path)) {
        return;
      }
      final parent = current.parent;
      if (_comparablePath(parent.path) == _comparablePath(current.path) ||
          parent.path.length >= current.path.length) {
        return;
      }
      current = parent;
    }
  }

  static void _assertSafeRootLayout({
    required Directory documents,
    required Directory support,
    required Directory cache,
  }) {
    final documentPath = _comparablePath(documents.path);
    final supportPath = _comparablePath(support.path);
    final cachePath = _comparablePath(cache.path);
    for (final path in [documentPath, supportPath, cachePath]) {
      if (_isFileSystemRoot(path)) {
        throw const FileSystemException('Refusing to scan a filesystem root');
      }
    }
    if (_overlap(documentPath, supportPath)) {
      throw const FileSystemException('Application storage roots overlap');
    }
    if (_overlap(cachePath, documentPath) || _overlap(cachePath, supportPath)) {
      throw const FileSystemException('Cache overlaps application data');
    }
  }

  static void _assertSafeCanonicalLayout({
    required Directory? documents,
    required Directory? support,
    required Directory? cache,
  }) {
    final documentPath = _comparablePath(documents?.path);
    final supportPath = _comparablePath(support?.path);
    final cachePath = _comparablePath(cache?.path);
    if (documents != null &&
        support != null &&
        _overlap(documentPath, supportPath)) {
      throw const FileSystemException('Application storage roots overlap');
    }
    if (cache != null &&
        (_overlap(cachePath, documentPath) ||
            _overlap(cachePath, supportPath))) {
      throw const FileSystemException('Cache overlaps application data');
    }
  }

  static Future<int> _clearEntry(
    FileSystemEntity entity,
    _TraversalBudget budget, {
    required int depth,
  }) async {
    budget.visit(depth);
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      final length = await File(entity.path).length();
      await File(entity.path).delete();
      return length;
    }
    if (type != FileSystemEntityType.directory) return 0;

    var bytes = 0;
    var emptied = true;
    await for (final child in Directory(entity.path).list(followLinks: false)) {
      final childType = await FileSystemEntity.type(
        child.path,
        followLinks: false,
      );
      if (childType == FileSystemEntityType.file) {
        budget.visit(depth + 1);
        final length = await File(child.path).length();
        await File(child.path).delete();
        bytes += length;
      } else if (childType == FileSystemEntityType.directory) {
        bytes += await _clearEntry(child, budget, depth: depth + 1);
      } else {
        budget.visit(depth + 1);
        // Never follow or remove links and special entries in the cache.
        emptied = false;
      }
    }
    if (emptied &&
        await FileSystemEntity.type(entity.path, followLinks: false) ==
            FileSystemEntityType.directory) {
      try {
        // Non-recursive deletion ensures a concurrently introduced link cannot
        // redirect the operation outside the already scanned cache tree.
        await Directory(entity.path).delete();
      } on FileSystemException {
        // A link or concurrent entry can keep the now-safe directory behind.
      }
    }
    return bytes;
  }

  static String _comparablePath(String? path) {
    if (path == null || path.isEmpty) return '';
    final normalized = File(path).absolute.uri
        .normalizePath()
        .toFilePath()
        .replaceAll('\\', '/');
    final lower = Platform.isWindows ? normalized.toLowerCase() : normalized;
    if (lower.length > 1 && lower.endsWith('/')) {
      return lower.substring(0, lower.length - 1);
    }
    return lower;
  }

  static bool _overlap(String first, String second) =>
      _isSameOrAncestor(first, second) || _isSameOrAncestor(second, first);

  static bool _isSameOrAncestor(String child, String parent) {
    if (child.isEmpty || parent.isEmpty) return false;
    if (child == parent) return true;
    return child.startsWith(parent.endsWith('/') ? parent : '$parent/');
  }

  static bool _isFileSystemRoot(String path) =>
      path == '/' || RegExp(r'^[a-z]:$').hasMatch(path);
}

final class _Counter {
  int files = 0;
  int bytes = 0;

  void add(int value) {
    files++;
    bytes += value;
  }
}

final class _TraversalBudget {
  _TraversalBudget([this._visited = 0]);
  var _visited = 0;

  int get visitedCount => _visited;

  void visit(int depth) {
    if (depth > LocalStorageStatsRepository.maxTraversalDepth ||
        ++_visited > LocalStorageStatsRepository.maxTraversalEntries) {
      throw const FileSystemException('Storage traversal limit exceeded');
    }
  }
}

List<(int, int)> _scanTargetsInIsolate(
  List<(int, String, int, bool)> targets,
  int initialVisited,
  String? dbPath,
) {
  final totals = [
    for (var i = 0; i < StorageCategory.values.length; i++) _Counter(),
  ];
  final budget = _TraversalBudget(initialVisited);
  for (final (categoryIndex, path, expectedMode, requiredRoot) in targets) {
    final expectedType = switch (expectedMode) {
      0 => FileSystemEntityType.file,
      1 => FileSystemEntityType.directory,
      _ => null,
    };
    _scanPathSync(
      path,
      totals[categoryIndex],
      budget,
      requiredRoot: requiredRoot,
      expectedType: expectedType,
    );
  }
  if (dbPath != null) {
    _reallocateSqliteTrashUsage(dbPath, totals);
  }
  return [for (final c in totals) (c.files, c.bytes)];
}

void _reallocateSqliteTrashUsage(String dbPath, List<_Counter> totals) {
  if (FileSystemEntity.typeSync(dbPath, followLinks: false) !=
      FileSystemEntityType.file) {
    return;
  }
  sqlite.Database? database;
  try {
    database = sqlite.sqlite3.open(dbPath, mode: sqlite.OpenMode.readOnly);
    database.execute('PRAGMA query_only = ON;');
    database.execute('PRAGMA busy_timeout = 2000;');
    final rows = database.select(
      'SELECT '
      'COUNT(*) AS doc_count, '
      'COALESCE(SUM(LENGTH(CAST(document AS BLOB))), 0) AS doc_bytes '
      'FROM nyx_documents '
      'WHERE namespace IN (?, ?)',
      [LocalTrashRepository.namespace, LocalTrashRepository.payloadNamespace],
    );
    if (rows.isEmpty) return;
    final docCount = (rows.first['doc_count'] as int?) ?? 0;
    final docBytes = (rows.first['doc_bytes'] as int?) ?? 0;
    if (docCount <= 0 && docBytes <= 0) return;
    final dbCounter = totals[StorageCategory.database.index];
    final trashCounter = totals[StorageCategory.trash.index];
    final allocated = docBytes.clamp(0, dbCounter.bytes);
    dbCounter.bytes -= allocated;
    trashCounter.bytes += allocated;
    trashCounter.files += docCount;
  } on sqlite.SqliteException {
    // 仅在数据库可读且已建表时拆出回收站占用，异常时回退为文件系统统计。
  } finally {
    database?.close();
  }
}

void _scanPathSync(
  String path,
  _Counter counter,
  _TraversalBudget budget, {
  int depth = 0,
  bool requiredRoot = false,
  FileSystemEntityType? expectedType,
}) {
  budget.visit(depth);
  try {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (requiredRoot && type != FileSystemEntityType.directory) {
      throw FileSystemException('Invalid application storage root', path);
    }
    if (expectedType != null && expectedType != type) return;
    if (type == FileSystemEntityType.file) {
      counter.add(File(path).lengthSync());
    } else if (type == FileSystemEntityType.directory) {
      for (final child in Directory(path).listSync(followLinks: false)) {
        _scanPathSync(child.path, counter, budget, depth: depth + 1);
      }
    }
  } on FileSystemException catch (error) {
    final missing =
        error.osError?.errorCode == 2 ||
        (Platform.isWindows && error.osError?.errorCode == 3);
    if (requiredRoot || !missing) rethrow;
  }
}
