// 分离会话 JSON 的同步快照准备、磁盘冲突检查与分阶段原子发布。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_session_failure.dart';
import 'chat_session_file_store.dart';
import 'chat_session_mapper.dart';

/// 必须在首次 await 前创建，并在仓库共享的每路径写入队列中发布。
/// JSON 仍是权威来源；这里不维护索引，也不删除失败或过期的暂存文件。
final class ChatSessionJsonPublication {
  ChatSessionJsonPublication(this.store, this.snapshot)
    : _bytes = ChatSessionMapper.encodeBytes(snapshot);

  final ChatSessionFileStore store;
  final ChatSessionSnapshot snapshot;
  final Uint8List _bytes;

  Future<bool> publish(Directory root) =>
      _stageAndPublish(root, canPublish: () => _shouldPublish(root));

  Future<bool> restoreIfAbsent(Directory root, {bool Function()? isCurrent}) =>
      _stageAndPublish(
        root,
        canPublish: () async {
          if (isCurrent?.call() == false) return false;
          await store.checkRoot(root);
          final kind = await store.childType(root, '${snapshot.id}.json');
          return isCurrent?.call() != false &&
              kind == FileSystemEntityType.notFound;
        },
        isCurrent: isCurrent,
      );

  Future<bool> publishGuarded(
    Directory root, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || snapshot.revision != expectedRevision + 1) return false;
    return _stageAndPublish(
      root,
      canPublish: () async {
        if (!isCurrent()) return false;
        await store.checkRoot(root);
        final current = ChatSessionMapper.decode(
          await store.read(store.sessionFile(root, snapshot.id)),
          fileId: snapshot.id,
          recoverInterrupted: false,
        );
        return isCurrent() &&
            current.revision == expectedRevision &&
            _sameIdentity(current);
      },
      isCurrent: isCurrent,
    );
  }

  Future<bool> _stageAndPublish(
    Directory root, {
    required Future<bool> Function() canPublish,
    bool Function()? isCurrent,
  }) async {
    if (!await canPublish()) return false;
    final pending = await store.stage(root, snapshot.id, _bytes);
    // IO 后重新核验权威文件，禁止覆盖新出现的损坏、外来或较新文档。
    if (!await canPublish()) return false;
    final destination = store.sessionFile(root, snapshot.id);
    if (isCurrent != null) {
      return store.publishGuarded(pending, destination, isCurrent: isCurrent);
    }
    await store.publish(pending, destination);
    return true;
  }

  Future<bool> _shouldPublish(Directory root) async {
    await store.checkRoot(root);
    final kind = await store.childType(root, '${snapshot.id}.json');
    if (kind == FileSystemEntityType.notFound) return true;
    if (kind != FileSystemEntityType.file) _conflict();
    final storedBytes = await store.read(store.sessionFile(root, snapshot.id));
    final current = ChatSessionMapper.decode(
      storedBytes,
      fileId: snapshot.id,
      recoverInterrupted: false,
    );
    if (!_sameIdentity(current)) _conflict();
    if (current.revision > snapshot.revision) return false;
    if (current.revision == snapshot.revision) {
      final committed = ChatSessionMapper.encodeBytes(current);
      if (committed.length != _bytes.length) _conflict();
      for (var index = 0; index < _bytes.length; index++) {
        if (committed[index] != _bytes[index]) _conflict();
      }
      // 内容相同的旧版本仍按现有规则升级；读取和备份本身不触发重写。
      final document =
          jsonDecode(utf8.decode(storedBytes)) as Map<String, dynamic>;
      return document['version'] != ChatSessionMapper.currentVersion;
    }
    return true;
  }

  bool _sameIdentity(ChatSessionSnapshot current) =>
      current.character.id == snapshot.character.id &&
      current.createdAt.isAtSameMomentAs(snapshot.createdAt);

  Never _conflict() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
