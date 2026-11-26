// 安全扫描应用私有目录，并将缓存删除严格限制在不与用户数据重叠的缓存树。
import 'dart:io';

import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:path_provider/path_provider.dart';

typedef StorageDirectoryProvider = Future<Directory> Function();

final class LocalStorageStatsRepository implements StorageStatsRepository {
  LocalStorageStatsRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this._supportDirectory = getApplicationSupportDirectory,
    this._cacheDirectory = getTemporaryDirectory,
  });

  static const maxTraversalEntries = 200000;
  static const maxTraversalDepth = 64;

  final StorageDirectoryProvider _documentsDirectory;
  final StorageDirectoryProvider _supportDirectory;
  final StorageDirectoryProvider _cacheDirectory;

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

    final documents = await _safeRoot(suppliedDocuments);
    final support = await _safeRoot(suppliedSupport);
    final cache = await _safeRoot(suppliedCache);
    _assertSafeCanonicalLayout(
      documents: documents,
      support: support,
      cache: cache,
    );

    final totals = {
      for (final category in StorageCategory.values) category: _Counter(),
    };
    final budget = _TraversalBudget();
    if (documents != null) {
      final sessions = totals[StorageCategory.sessions]!;
      await _scanPath(
        Directory.fromUri(documents.uri.resolve('chat-sessions-v1/')),
        sessions,
        budget,
      );
      await _scanRootFiles(
        documents,
        sessions,
        budget,
        (name) =>
            name == 'chat-history-organization-v1.json' ||
            (name.startsWith('nyx-chat-bookmarks-v1-') &&
                name.endsWith('.json')),
      );

      await _scanPath(
        Directory.fromUri(documents.uri.resolve('characters-v1/')),
        totals[StorageCategory.charactersAndAvatars]!,
        budget,
      );
      await _scanPath(
        File.fromUri(documents.uri.resolve('nyx-character-organization.json')),
        totals[StorageCategory.charactersAndAvatars]!,
        budget,
      );
      await _scanPath(
        File.fromUri(documents.uri.resolve('chat-resource-catalog.json')),
        totals[StorageCategory.resourceCatalog]!,
        budget,
      );

      final appearance = totals[StorageCategory.appearanceBackgrounds]!;
      for (final name in const [
        'nyx-appearance.json',
        'nyx-background-image.json',
      ]) {
        await _scanPath(
          File.fromUri(documents.uri.resolve(name)),
          appearance,
          budget,
        );
      }
      await _scanPath(
        File.fromUri(documents.uri.resolve('nyx-trash-v1.json')),
        totals[StorageCategory.trash]!,
        budget,
      );
      await _scanPath(
        Directory.fromUri(documents.uri.resolve('plugin-session-state-v1/')),
        totals[StorageCategory.plugins]!,
        budget,
      );
    }
    if (support != null) {
      await _scanPath(
        Directory.fromUri(support.uri.resolve('background-images-v1/')),
        totals[StorageCategory.appearanceBackgrounds]!,
        budget,
      );
      await _scanPath(
        Directory.fromUri(support.uri.resolve('plugins-v1/')),
        totals[StorageCategory.plugins]!,
        budget,
      );
    }
    if (cache != null) {
      await _scanPath(cache, totals[StorageCategory.temporaryCache]!, budget);
    }
    return StorageUsageSnapshot([
      for (final category in StorageCategory.values)
        StorageUsage(
          category: category,
          fileCount: totals[category]!.files,
          byteCount: totals[category]!.bytes,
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

    final documents = await _safeRoot(suppliedDocuments);
    final support = await _safeRoot(suppliedSupport);
    final cache = await _safeRoot(suppliedCache);
    _assertSafeCanonicalLayout(
      documents: documents,
      support: support,
      cache: cache,
    );
    if (cache == null) return 0;

    final budget = _TraversalBudget();
    var bytes = 0;
    await for (final child in cache.list(followLinks: false)) {
      bytes += await _clearEntry(child, budget, depth: 1);
    }
    return bytes;
  }

  static Future<Directory?> _safeRoot(Directory supplied) async {
    final absolute = supplied.absolute;
    final type = await FileSystemEntity.type(absolute.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid application storage root');
    }
    await _rejectLinkedAncestry(absolute);
    final resolved = Directory(await absolute.resolveSymbolicLinks());
    if (await FileSystemEntity.type(resolved.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid application storage root');
    }
    return resolved;
  }

  static Future<void> _rejectLinkedAncestry(Directory directory) async {
    var current = directory.absolute;
    while (true) {
      final type = await FileSystemEntity.type(
        current.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.link) {
        throw const FileSystemException(
          'Application storage root crosses a symbolic link',
        );
      }
      if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid application storage root');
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

  static Future<void> _scanPath(
    FileSystemEntity entity,
    _Counter counter,
    _TraversalBudget budget, [
    int depth = 0,
  ]) async {
    budget.visit(depth);
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      counter.add(await File(entity.path).length());
    } else if (type == FileSystemEntityType.directory) {
      await for (final child in Directory(
        entity.path,
      ).list(followLinks: false)) {
        await _scanPath(child, counter, budget, depth + 1);
      }
    }
    // Symlinks and special files are deliberately excluded from usage totals.
  }

  static Future<void> _scanRootFiles(
    Directory root,
    _Counter counter,
    _TraversalBudget budget,
    bool Function(String name) include,
  ) async {
    budget.visit(0);
    await for (final child in root.list(followLinks: false)) {
      budget.visit(1);
      final name = child.uri.pathSegments.last;
      if (!include(name)) continue;
      final type = await FileSystemEntity.type(child.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        counter.add(await File(child.path).length());
      }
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
        final length = await File(child.path).length();
        await File(child.path).delete();
        bytes += length;
      } else if (childType == FileSystemEntityType.directory) {
        bytes += await _clearEntry(child, budget, depth: depth + 1);
      } else {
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
    final normalized = File(path).absolute.path.replaceAll('\\', '/');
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
  var _visited = 0;

  void visit(int depth) {
    if (depth > LocalStorageStatsRepository.maxTraversalDepth ||
        ++_visited > LocalStorageStatsRepository.maxTraversalEntries) {
      throw const FileSystemException('Storage traversal limit exceeded');
    }
  }
}
