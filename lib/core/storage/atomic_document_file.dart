// 在应用文档目录内按可选字节上限读取单个文档，并以同目录暂存加一次重命名整份替换。
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// The document on disk, or the one being written, exceeds its size limit.
final class DocumentTooLargeException implements Exception {
  const DocumentTooLargeException();
}

/// The document on disk is no longer the one the caller started from.
final class DocumentConflictException implements Exception {
  const DocumentConflictException();
}

/// 写入租约在暂存文档发布前已失效。
final class DocumentWriteCancelledException implements Exception {
  const DocumentWriteCancelledException();
}

/// One named document kept directly in the app's documents directory.
///
/// A replacement is staged next to the document and published with a single
/// rename, so a reader sees either the old bytes or the new ones. Paths that
/// are not plain files are refused rather than followed. Other failures
/// surface as [FileSystemException].
final class AtomicDocumentFile {
  const AtomicDocumentFile({
    required this.fileName,
    required this.maxBytes,
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final String fileName;

  /// 为 null 时不设置产品字节配额。
  final int? maxBytes;
  final Future<Directory> Function() documentsDirectory;

  static final _queues = <String, Future<void>>{};
  static final _publications = <String, Future<void>>{};
  static final _pendingWrites = <Future<void>>{};

  /// Waits for document writes already queued in this isolate. Callers must
  /// stop scheduling new writes before using this during a restore barrier.
  static Future<void> drainWrites() async {
    while (_pendingWrites.isNotEmpty) {
      await Future.wait(_pendingWrites.toList());
    }
  }

  // 在目录解析前登记，排空屏障也必须等待尚未进入路径队列的写入。
  static Future<T> _track<T>(Future<T> Function() action) async {
    final settled = Completer<void>();
    _pendingWrites.add(settled.future);
    try {
      return await action();
    } finally {
      _pendingWrites.remove(settled.future);
      settled.complete();
    }
  }

  /// Runs [action] after every earlier action on this document has finished.
  ///
  /// Use it around a read–modify–[replace] sequence. Only this isolate is
  /// covered; another process writing the file is caught by [replace].
  Future<T> exclusive<T>(Future<T> Function() action) => _track(() async {
    final root = await _root();
    return _serialize(root, _queues, action);
  });

  Future<T> _serialize<T>(
    Directory root,
    Map<String, Future<void>> queue,
    Future<T> Function() action,
  ) async {
    final path = File.fromUri(root.uri.resolve(fileName)).path;
    final key = Platform.isWindows ? path.toLowerCase() : path;
    final previous = queue[key];
    final release = Completer<void>();
    final turn = release.future;
    queue[key] = turn;
    if (previous != null) await previous;
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(queue[key], turn)) queue.remove(key);
    }
  }

  /// The document's bytes, or null when it has never been written.
  Future<Uint8List?> read() async => _read(await _root());

  /// Replaces the document with [next] if it still holds [expected]; null
  /// means it must not exist yet. Throws [DocumentConflictException] otherwise.
  /// [isCurrent] is checked immediately before dispatching the rename.
  Future<void> replace({
    required Uint8List? expected,
    required Uint8List next,
    bool Function()? isCurrent,
  }) async {
    final limit = maxBytes;
    if (limit != null && next.length > limit) {
      throw const DocumentTooLargeException();
    }
    // 调用方可以复用缓冲区；CAS 与发布内容必须绑定调用瞬间的字节。
    final before = expected == null ? null : Uint8List.fromList(expected);
    final bytes = Uint8List.fromList(next);
    await _track(() async {
      final root = await _root();
      // 独立发布队列允许 replace 在 exclusive 内调用，同时阻止直接 CAS 竞争。
      await _serialize(
        root,
        _publications,
        () => _replace(root, before, bytes, isCurrent),
      );
    });
  }

  /// Deletes this document after all earlier atomic publications settle.
  Future<void> delete() async {
    await _track(() async {
      final root = await _root();
      await _serialize(root, _publications, () async {
        final file = File.fromUri(root.uri.resolve(fileName));
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        if (type == FileSystemEntityType.notFound) return;
        if (type != FileSystemEntityType.file) {
          throw const FileSystemException('Document path is not a file');
        }
        await file.delete();
      });
    });
  }

  Future<void> _replace(
    Directory root,
    Uint8List? expected,
    Uint8List next,
    bool Function()? isCurrent,
  ) async {
    final staged = File.fromUri(root.uri.resolve('.$fileName-${_nonce()}.tmp'));
    await staged.create(exclusive: true);
    try {
      await staged.writeAsBytes(next, flush: true);
      // Compare after staging, so the check sits right next to the rename.
      if (!_equal(await _read(root), expected)) {
        throw const DocumentConflictException();
      }
      if (await FileSystemEntity.type(staged.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FileSystemException('Invalid staged document');
      }
      if (isCurrent?.call() == false) {
        throw const DocumentWriteCancelledException();
      }
      // Never delete the committed file first or fall back to copying.
      await staged.rename(File.fromUri(root.uri.resolve(fileName)).path);
    } catch (_) {
      try {
        if (await FileSystemEntity.type(staged.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await staged.delete();
        }
      } on FileSystemException {
        // A leftover staged file is never read back.
      }
      rethrow;
    }
  }

  Future<Directory> _root() async {
    final root = await documentsDirectory();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable documents directory');
    }
    return root;
  }

  Future<Uint8List?> _read(Directory root) async {
    final file = File.fromUri(root.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      // Some access errors also report notFound. Only a readable listing
      // without the name proves that the document is absent.
      await for (final child in root.list(followLinks: false)) {
        final name = child.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if ((Platform.isWindows ? name.toLowerCase() : name) ==
            (Platform.isWindows ? fileName.toLowerCase() : fileName)) {
          throw const FileSystemException('Unreadable document');
        }
      }
      return null;
    }
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Document path is not a file');
    }
    final limit = maxBytes;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(
      0,
      limit == null ? null : limit + 1,
    )) {
      bytes.add(chunk);
      if (limit != null && bytes.length > limit) {
        throw const DocumentTooLargeException();
      }
    }
    return bytes.takeBytes();
  }

  static String _nonce() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static bool _equal(Uint8List? a, Uint8List? b) {
    if (a == null || b == null) return a == null && b == null;
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}
