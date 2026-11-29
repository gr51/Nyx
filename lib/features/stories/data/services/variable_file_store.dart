// 封装全局变量文件的有界读取、路径串行化和带租约检查的原子发布。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/chat_session_failure.dart';

/// Single isolate owns this file. No copy/delete publication fallback,
/// cross-process transaction, or directory-fsync durability guarantee.
class VariableFileStore {
  const VariableFileStore({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  static const fileName = 'global-variables-v1.json';
  static const pendingFileName = '.global-variables-v1.pending';
  static const maxBytes = 4 * 1024 * 1024;
  final Future<Directory> Function() documentsDirectory;
  static final _queues = <String, Future<void>>{};

  /// Producers must be paused first; drain every accepted variable transaction.
  static Future<void> drainWrites() async {
    while (_queues.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_queues.values));
    }
  }

  Future<T> exclusive<T>(Future<T> Function(File file) action) async {
    final directory = await documentsDirectory();
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
    final root = Directory(await directory.resolveSymbolicLinks());
    final file = File.fromUri(root.uri.resolve(fileName));
    final key = Platform.isWindows ? file.path.toLowerCase() : file.path;
    final previous = _queues[key];
    final release = Completer<void>();
    _queues[key] = release.future;
    if (previous != null) {
      await previous;
    }
    try {
      return await action(file);
    } finally {
      release.complete();
      if (identical(_queues[key], release.future)) {
        _queues.remove(key);
      }
    }
  }

  Future<Uint8List?> read(File file) async {
    await _checkParent(file);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await for (final child in file.parent.list(followLinks: false)) {
        final name = child.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if ((Platform.isWindows ? name.toLowerCase() : name) == fileName) {
          throw const ChatSessionFailure(ChatSessionFailureKind.load);
        }
      }
      return null;
    }
    if (type != FileSystemEntityType.file) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, maxBytes + 1)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
      }
    }
    return bytes.takeBytes();
  }

  Future<File> stage(File destination, Uint8List bytes) async {
    await _checkParent(destination);
    if (bytes.length > maxBytes) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final pending = File.fromUri(
      destination.parent.uri.resolve(pendingFileName),
    );
    final type = await FileSystemEntity.type(pending.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await pending.create(exclusive: true);
    } else if (type != FileSystemEntityType.file) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
    // One bounded staging slot, always ignored by load. A new transaction can
    // reuse it only after successfully reading/validating the committed file.
    await pending.writeAsBytes(bytes, flush: true);
    return pending;
  }

  /// Check immediately before submitting rename, after all awaited preparation.
  /// Revocation after that linearization point cannot undo a transaction.
  Future<bool> publish(File pending, File destination,
      bool Function() canCommit) async {
    await _checkParent(destination);
    if (await FileSystemEntity.type(pending.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
    if (!canCommit()) {
      return false;
    }
    await pending.rename(destination.path);
    return true;
  }

  static Future<void> _checkParent(File file) async {
    if (await FileSystemEntity.type(file.parent.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
  }

  static bool sameBytes(Uint8List? a, Uint8List? b) {
    if (a == null || b == null) {
      return a == null && b == null;
    }
    if (a.length != b.length) {
      return false;
    }
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) {
        return false;
      }
    }
    return true;
  }
}
