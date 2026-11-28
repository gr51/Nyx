// 封装会话目录检查、有界读取及同目录临时文件发布，失败时保留未提交数据。
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../domain/models/chat_session_failure.dart';
import 'chat_session_mapper.dart';

/// Small IO boundary; tests can fail publication without touching committed data.
class ChatSessionFileStore {
  const ChatSessionFileStore({this.directoryName = defaultDirectoryName});

  static const defaultDirectoryName = 'chat-sessions-v1';
  final String directoryName;

  Future<Directory> documents(Directory directory) async {
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable documents directory');
    }
    // The provider's documents directory is the trusted boundary. Resolve its
    // platform aliases once; all children below it must be real files/directories.
    return Directory(await directory.resolveSymbolicLinks());
  }

  Future<Directory?> root(Directory documents, {required bool create}) async {
    final name = directoryName;
    if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(name)) {
      throw const FileSystemException('Invalid sessions directory name');
    }
    final root = Directory.fromUri(documents.uri.resolve('$name/'));
    final kind = await childType(documents, name);
    if (kind == FileSystemEntityType.notFound) {
      if (!create) return null;
      await root.create();
    } else if (kind != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid sessions directory');
    }
    await checkRoot(root);
    return root;
  }

  Future<void> checkRoot(Directory root) async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid sessions directory');
    }
  }

  /// `type` also returns notFound for access errors. Confirm absence by listing
  /// the parent so an unreadable directory never becomes an empty history.
  Future<FileSystemEntityType> childType(Directory parent, String name) async {
    final path = File.fromUri(parent.uri.resolve(name)).path;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.notFound) return type;
    await for (final child in parent.list(followLinks: false)) {
      if (entryName(child) == name) {
        throw const FileSystemException('Unreadable storage entry');
      }
    }
    return FileSystemEntityType.notFound;
  }

  String entryName(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);

  File sessionFile(Directory root, String id) =>
      File.fromUri(root.uri.resolve('$id.json'));

  Future<Uint8List> read(File file) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    if (await file.length() > ChatSessionMapper.maxFileBytes) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final bytes = BytesBuilder(copy: false);
    // Bound the actual read too, in case a file grows after the length check.
    await for (final chunk in file.openRead(
      0,
      ChatSessionMapper.maxFileBytes + 1,
    )) {
      bytes.add(chunk);
      if (bytes.length > ChatSessionMapper.maxFileBytes) {
        throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
      }
    }
    return bytes.takeBytes();
  }

  Future<File> stage(Directory root, String id, List<int> bytes) async {
    await checkRoot(root);
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final pending = File.fromUri(root.uri.resolve('.pending-$id-$nonce.tmp'));
    await pending.create(exclusive: true);
    await pending.writeAsBytes(bytes, flush: true);
    // No cleanup on failure: a pending file may hold the only recent snapshot.
    return pending;
  }

  /// The final synchronous lease check is the admission boundary: after the
  /// rename is issued, revocation cannot cancel an OS operation in flight.
  Future<bool> publishGuarded(
    File pending,
    File destination, {
    required bool Function() isCurrent,
  }) async {
    await checkRoot(destination.parent);
    if (await FileSystemEntity.type(pending.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Invalid pending session');
    }
    if (!isCurrent()) return false;
    await pending.rename(destination.path);
    return true;
  }

  Future<void> publish(File pending, File destination) async {
    await checkRoot(destination.parent);
    if (await FileSystemEntity.type(pending.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Invalid pending session');
    }
    // A single same-directory OS rename replaces the file. Never delete the
    // committed destination first, and never fall back to copy/delete.
    await pending.rename(destination.path);
  }
}
