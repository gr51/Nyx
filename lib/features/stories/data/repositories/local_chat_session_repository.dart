// 管理本机独立会话文档、损坏记录警告及按修订号串行发布的完整快照。
import 'dart:io';
import 'dart:convert';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/domain/models/trash_item.dart';
import 'package:nyx/domain/repositories/trash_repository.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';

import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../services/chat_session_file_store.dart';
import '../services/chat_session_mapper.dart';
import '../services/chat_session_json_publication.dart';
import '../services/chat_session_json_reader.dart';

final class LocalChatSessionRepository
    implements
        ChatSessionRepository,
        ChatSessionDeletion,
        ChatSessionGuardedWrite,
        ChatSessionGuardedCreate,
        ChatSessionRestore {
  const LocalChatSessionRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this.directoryName = ChatSessionFileStore.defaultDirectoryName,
    ChatSessionFileStore? fileStore,
    this.trashRepository,
    this.memoryRepository,
  }) : _injectedFileStore = fileStore;

  final Future<Directory> Function() _documentsDirectory;
  final String directoryName;
  final ChatSessionFileStore? _injectedFileStore;
  final TrashRepository? trashRepository;
  final MemoryRepository? memoryRepository;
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
      final store = _fileStore;
      final documents = await store.documents(await _documentsDirectory());
      return await ChatSessionJsonReader(store)
          .loadAll(documents, waitForDeletion: _waitForDeletion);
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.load);
    }
  }

  @override
  Future<void> save(ChatSessionSnapshot snapshot) async {
    try {
      // 在首次 await 前验证并捕获文档，避免等待目录时正文被调用方修改。
      final store = _fileStore;
      final publication = ChatSessionJsonPublication(store, snapshot);
      final documents = await store.documents(await _documentsDirectory());
      final root = (await store.root(documents, create: true))!;
      final destination = store.sessionFile(root, snapshot.id);
      await _enqueue(destination, () => publication.publish(root));
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  @override
  Future<bool> restoreIfAbsent(ChatSessionSnapshot snapshot) async {
    try {
      final store = _fileStore;
      final publication = ChatSessionJsonPublication(store, snapshot);
      final documents = await store.documents(await _documentsDirectory());
      final root = (await store.root(documents, create: true))!;
      final destination = store.sessionFile(root, snapshot.id);
      return await _enqueue(
        destination,
        () => publication.restoreIfAbsent(root),
      );
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  @override
  Future<bool> createGuarded(
    ChatSessionSnapshot snapshot, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return false;
    try {
      final store = _fileStore;
      final publication = ChatSessionJsonPublication(store, snapshot);
      final documents = await store.documents(await _documentsDirectory());
      if (!isCurrent()) return false;
      final root = (await store.root(documents, create: true))!;
      final destination = store.sessionFile(root, snapshot.id);
      return await _enqueue(
        destination,
        () => publication.restoreIfAbsent(root, isCurrent: isCurrent),
      );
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
      final store = _fileStore;
      final publication = ChatSessionJsonPublication(store, snapshot);
      final documents = await store.documents(await _documentsDirectory());
      final root = await store.root(documents, create: false);
      if (root == null || !isCurrent()) return false;
      final destination = store.sessionFile(root, snapshot.id);
      return await _enqueue(
        destination,
        () => publication.publishGuarded(
          root,
          expectedRevision: expectedRevision,
          isCurrent: isCurrent,
        ),
      );
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  static Future<void> _waitForDeletion(File file) async {
    // 删除先写回收站再移除文件；普通原子保存不阻塞读取。
    while (true) {
      final pending = _deletions[_pathKey(file)];
      if (pending == null) return;
      await pending;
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
    final sessionDocument = ChatSessionMapper.encode(snapshot);
    final memoryDocument = await _captureSessionMemoryDocument(snapshot.id);
    final payload = memoryDocument == null
        ? sessionDocument
        : <String, Object?>{
            'format': 'nyx-session-trash',
            'version': 1,
            'sessionId': snapshot.id,
            'session': sessionDocument,
            'sessionMemory': memoryDocument,
          };
    await trash.moveToTrash(
      TrashItem.forDeletion(
        category: TrashItemCategory.session,
        originalId: snapshot.id,
        title: ChatSession.fromSnapshot(snapshot).title,
        payload: payload,
      ),
    );
  }

  Future<Map<String, Object?>?> _captureSessionMemoryDocument(
    String sessionId,
  ) async {
    final memory = memoryRepository;
    if (memory == null) return null;
    try {
      final SessionMemory captured;
      if (memory is SessionMemoryRepository) {
        captured = await memory.loadSessionMemory(sessionId);
      } else {
        captured = (
          entries: await memory.loadEntries(sessionId),
          injectionSettings: null,
        );
      }
      if (captured.entries.isEmpty && captured.injectionSettings == null) {
        return null;
      }
      final encoded = MemoryMapper.encodeEntries(
        sessionId,
        captured.entries,
        injectionSettings: captured.injectionSettings,
      );
      final decoded = jsonDecode(utf8.decode(encoded));
      return decoded is Map<String, Object?> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Never _conflict() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
