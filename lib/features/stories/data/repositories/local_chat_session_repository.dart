// 管理本机独立会话文档、损坏记录警告及按修订号串行发布的完整快照。
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../services/chat_session_file_store.dart';
import '../services/chat_session_mapper.dart';
import '../services/chat_session_portrait_resolver.dart';

final class LocalChatSessionRepository
    implements
        ChatSessionRepository,
        ChatSessionDeletion,
        ChatSessionGuardedWrite,
        ChatSessionRestore {
  const LocalChatSessionRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this.directoryName = ChatSessionFileStore.defaultDirectoryName,
    ChatSessionFileStore? fileStore,
    this.trashRepository,
  }) : _injectedFileStore = fileStore;

  final Future<Directory> Function() _documentsDirectory;
  final String directoryName;
  final ChatSessionFileStore? _injectedFileStore;
  final TrashRepository? trashRepository;
  ChatSessionFileStore get _fileStore =>
      _injectedFileStore ?? ChatSessionFileStore(directoryName: directoryName);

  // All instances in this isolate share a per-path queue. No independent index
  // can disagree with the files. Cross-process writers are not supported.
  static final _writes = <String, Future<void>>{};
  static final _deletions = <String, Future<void>>{};

  /// Call only after the shell has stopped session write scheduling.
  static Future<void> drainWrites() async {
    while (_writes.isNotEmpty || _deletions.isNotEmpty) {
      await Future.wait([..._writes.values, ..._deletions.values]);
    }
  }

  @override
  Future<ChatSessionsLoadResult> loadAll() async {
    try {
      final documents = await _fileStore.documents(await _documentsDirectory());
      final root = await _fileStore.root(documents, create: false);
      if (root == null) {
        return ChatSessionsLoadResult(sessions: const []);
      }
      final sessions = <ChatSessionSnapshot>[];
      var unreadable = false;
      await for (final entry in root.list(followLinks: false)) {
        final name = _fileStore.entryName(entry);
        // Uncommitted/unknown data is not history and is never removed.
        if (!name.endsWith('.json')) {
          continue;
        }
        final id = name.substring(0, name.length - 5);
        if (!ChatSessionMapper.isSafeId(id) || entry is! File) {
          unreadable = true;
          continue;
        }
        try {
          // 删除先写回收站再移除文件；读取只等待在途删除，不阻塞原子保存的并发读取。
          while (true) {
            final pending = _deletions[_pathKey(entry)];
            if (pending == null) break;
            await pending;
          }
          await _fileStore.checkRoot(root);
          if (await _fileStore.childType(root, name) ==
              FileSystemEntityType.notFound) {
            continue;
          }
          final snapshot = ChatSessionMapper.decode(
            await _fileStore.read(entry),
            fileId: id,
          );
          sessions.add(await restoreChatSessionPortrait(snapshot, documents));
        } on ChatSessionFailure {
          unreadable = true;
        } on FileSystemException {
          unreadable = true;
        }
      }
      // A listing/read failure of the directory itself is not partial success.
      await _fileStore.checkRoot(root);
      sessions.sort((a, b) {
        final order = b.updatedAt.compareTo(a.updatedAt);
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
      return ChatSessionsLoadResult(
        sessions: sessions,
        hasUnreadableRecords: unreadable,
      );
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
  }

  @override
  Future<void> save(ChatSessionSnapshot snapshot) async {
    try {
      // Validate and capture everything before the first await.
      final bytes = ChatSessionMapper.encodeBytes(snapshot);
      final documents = await _fileStore.documents(await _documentsDirectory());
      final root = (await _fileStore.root(documents, create: true))!;
      final destination = _fileStore.sessionFile(root, snapshot.id);
      await _enqueue(destination, () async {
        if (!await _shouldPublish(root, snapshot, bytes)) {
          return;
        }
        final pending = await _fileStore.stage(root, snapshot.id, bytes);
        // Recheck after IO, never overwrite a newly corrupt/foreign main file.
        if (!await _shouldPublish(root, snapshot, bytes)) {
          return;
        }
        await _fileStore.publish(pending, destination);
      });
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  @override
  Future<bool> restoreIfAbsent(ChatSessionSnapshot snapshot) async {
    try {
      final bytes = ChatSessionMapper.encodeBytes(snapshot);
      final store = _fileStore;
      final documents = await store.documents(await _documentsDirectory());
      final root = (await store.root(documents, create: true))!;
      final destination = store.sessionFile(root, snapshot.id);
      final name = '${snapshot.id}.json';
      return await _enqueue(destination, () async {
        Future<bool> absent() async {
          await store.checkRoot(root);
          return await store.childType(root, name) ==
              FileSystemEntityType.notFound;
        }

        if (!await absent()) return false;
        final pending = await store.stage(root, snapshot.id, bytes);
        if (!await absent()) return false;
        await store.publish(pending, destination);
        return true;
      });
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || snapshot.revision != expectedRevision + 1) return false;
    try {
      final bytes = ChatSessionMapper.encodeBytes(snapshot);
      final store = _fileStore;
      final documents = await store.documents(await _documentsDirectory());
      final root = await store.root(documents, create: false);
      if (root == null || !isCurrent()) return false;
      final destination = store.sessionFile(root, snapshot.id);
      return await _enqueue(destination, () async {
        Future<bool> matches() async {
          if (!isCurrent()) return false;
          await store.checkRoot(root);
          final current = ChatSessionMapper.decode(
            await store.read(destination),
            fileId: snapshot.id,
            recoverInterrupted: false,
          );
          return isCurrent() &&
              current.revision == expectedRevision &&
              current.character.id == snapshot.character.id &&
              current.createdAt.isAtSameMomentAs(snapshot.createdAt);
        }

        if (!await matches()) return false;
        final pending = await store.stage(root, snapshot.id, bytes);
        if (!await matches()) return false;
        return store.publishGuarded(pending, destination, isCurrent: isCurrent);
      });
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  static String _pathKey(File file) =>
      Platform.isWindows ? file.path.toLowerCase() : file.path;

  Future<T> _enqueue<T>(File file, Future<T> Function() action) =>
      _serializeOn(_writes, file, action);

  static Future<T> _serializeOn<T>(
    Map<String, Future<void>> queue,
    File file,
    Future<T> Function() action,
  ) async {
    final key = _pathKey(file);
    final previous = queue[key] ?? Future<void>.value();
    final operation = previous.then((_) => action());
    final settled = operation.then<void>((_) {}, onError: (_) {});
    queue[key] = settled;
    try {
      return await operation;
    } finally {
      if (identical(queue[key], settled)) {
        queue.remove(key);
      }
    }
  }

  @override
  Future<void> delete(
    ChatSessionSnapshot snapshot, {
    required int savedRevision,
  }) async {
    try {
      if (!ChatSessionMapper.isSafeId(snapshot.id)) {
        _conflict();
      }
      final documents = await _fileStore.documents(await _documentsDirectory());
      final root = await _fileStore.root(documents, create: false);
      if (root == null) {
        if (savedRevision == 0) await _moveToTrash(snapshot);
        return;
      }
      final file = _fileStore.sessionFile(root, snapshot.id);
      await _serializeOn(
        _deletions,
        file,
        () => _enqueue(file, () async {
          await _fileStore.checkRoot(root);
          final kind = await _fileStore.childType(root, '${snapshot.id}.json');
          if (kind == FileSystemEntityType.notFound) {
            if (savedRevision == 0) await _moveToTrash(snapshot);
            return;
          }
          if (kind != FileSystemEntityType.file) {
            _conflict();
          }
          final stored = ChatSessionMapper.decode(
            await _fileStore.read(file),
            fileId: snapshot.id,
            recoverInterrupted: false,
          );
          if (stored.character.id != snapshot.character.id ||
              !stored.createdAt.isAtSameMomentAs(snapshot.createdAt) ||
              stored.revision != savedRevision) {
            _conflict();
          }
          if (snapshot.revision == savedRevision) {
            final expected = ChatSessionMapper.encodeBytes(snapshot);
            final actual = ChatSessionMapper.encodeBytes(stored);
            if (expected.length != actual.length) {
              _conflict();
            }
            for (var i = 0; i < expected.length; i++) {
              if (expected[i] != actual[i]) {
                _conflict();
              }
            }
          }
          // 包含删除时尚未落盘的草稿；拒绝用较旧的调用方快照覆盖已存正文。
          await _moveToTrash(
            snapshot.revision >= savedRevision ? snapshot : stored,
          );
          await _fileStore.checkRoot(root);
          await file.delete();
        }),
      );
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.delete);
    }
  }

  Future<void> _moveToTrash(ChatSessionSnapshot snapshot) async {
    final trash = trashRepository;
    if (trash == null) return;
    await trash.moveToTrash(
      TrashItem.forDeletion(
        category: TrashItemCategory.session,
        originalId: snapshot.id,
        title: ChatSession.fromSnapshot(snapshot).title,
        payload: ChatSessionMapper.encode(snapshot),
      ),
    );
  }

  Future<bool> _shouldPublish(
    Directory root,
    ChatSessionSnapshot incoming,
    List<int> bytes,
  ) async {
    await _fileStore.checkRoot(root);
    final name = '${incoming.id}.json';
    final kind = await _fileStore.childType(root, name);
    if (kind == FileSystemEntityType.notFound) {
      return true;
    }
    if (kind != FileSystemEntityType.file) {
      _conflict();
    }
    final storedBytes = await _fileStore.read(
      _fileStore.sessionFile(root, incoming.id),
    );
    final current = ChatSessionMapper.decode(
      storedBytes,
      fileId: incoming.id,
      recoverInterrupted: false,
    );
    if (current.character.id != incoming.character.id ||
        !current.createdAt.isAtSameMomentAs(incoming.createdAt)) {
      _conflict();
    }
    if (current.revision > incoming.revision) {
      return false;
    }
    if (current.revision == incoming.revision) {
      final committed = ChatSessionMapper.encodeBytes(current);
      if (committed.length != bytes.length) {
        _conflict();
      }
      for (var index = 0; index < bytes.length; index++) {
        if (committed[index] != bytes[index]) {
          _conflict();
        }
      }
      // Equal legacy contents still need publication in the current format.
      // Decode has already checked the exact versioned schema and byte bound.
      final storedDocument =
          jsonDecode(utf8.decode(storedBytes)) as Map<String, dynamic>;
      return storedDocument['version'] != ChatSessionMapper.currentVersion;
    }
    return true;
  }

  Never _conflict() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
