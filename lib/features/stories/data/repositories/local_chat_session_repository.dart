// 管理本机独立会话文档、损坏记录警告及按修订号串行发布的完整快照。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../services/chat_session_file_store.dart';
import '../services/chat_session_mapper.dart';
import '../services/chat_session_portrait_resolver.dart';

final class LocalChatSessionRepository implements ChatSessionRepository {
  const LocalChatSessionRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this.directoryName = ChatSessionFileStore.defaultDirectoryName,
    ChatSessionFileStore? fileStore,
  }) : _injectedFileStore = fileStore;

  final Future<Directory> Function() _documentsDirectory;
  final String directoryName;
  final ChatSessionFileStore? _injectedFileStore;
  ChatSessionFileStore get _fileStore =>
      _injectedFileStore ?? ChatSessionFileStore(directoryName: directoryName);

  // All instances in this isolate share a per-path queue. No independent index
  // can disagree with the files. Cross-process writers are not supported.
  static final _writes = <String, Future<void>>{};

  @override
  Future<ChatSessionsLoadResult> loadAll() async {
    try {
      final documents = await _fileStore.documents(await _documentsDirectory());
      final root = await _fileStore.root(documents, create: false);
      if (root == null) return ChatSessionsLoadResult(sessions: const []);
      final sessions = <ChatSessionSnapshot>[];
      var unreadable = false;
      await for (final entry in root.list(followLinks: false)) {
        final name = _fileStore.entryName(entry);
        // Uncommitted/unknown data is not history and is never removed.
        if (!name.endsWith('.json')) continue;
        final id = name.substring(0, name.length - 5);
        if (!ChatSessionMapper.isSafeId(id) || entry is! File) {
          unreadable = true;
          continue;
        }
        try {
          await _fileStore.checkRoot(root);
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
      final key = Platform.isWindows
          ? destination.path.toLowerCase()
          : destination.path;
      final previous = _writes[key] ?? Future<void>.value();
      final operation = previous.then((_) async {
        if (!await _shouldPublish(root, snapshot, bytes)) return;
        final pending = await _fileStore.stage(root, snapshot.id, bytes);
        // Recheck after IO, never overwrite a newly corrupt/foreign main file.
        if (!await _shouldPublish(root, snapshot, bytes)) return;
        await _fileStore.publish(pending, destination);
      });
      // The queue continues after a failed write; callers still see the failure.
      final settled = operation.then<void>((_) {}, onError: (Object _) {});
      _writes[key] = settled;
      try {
        await operation;
      } finally {
        if (identical(_writes[key], settled)) _writes.remove(key);
      }
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }

  Future<bool> _shouldPublish(
    Directory root,
    ChatSessionSnapshot incoming,
    List<int> bytes,
  ) async {
    await _fileStore.checkRoot(root);
    final name = '${incoming.id}.json';
    final kind = await _fileStore.childType(root, name);
    if (kind == FileSystemEntityType.notFound) return true;
    if (kind != FileSystemEntityType.file) _conflict();
    final current = ChatSessionMapper.decode(
      await _fileStore.read(_fileStore.sessionFile(root, incoming.id)),
      fileId: incoming.id,
      recoverInterrupted: false,
    );
    if (current.character.id != incoming.character.id ||
        !current.createdAt.isAtSameMomentAs(incoming.createdAt)) {
      _conflict();
    }
    if (current.revision > incoming.revision) return false;
    if (current.revision == incoming.revision) {
      final committed = ChatSessionMapper.encodeBytes(current);
      if (committed.length != bytes.length) _conflict();
      for (var index = 0; index < bytes.length; index++) {
        if (committed[index] != bytes[index]) _conflict();
      }
      return false;
    }
    return true;
  }

  Never _conflict() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
