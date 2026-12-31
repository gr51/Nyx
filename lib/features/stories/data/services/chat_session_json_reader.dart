// 只读导入既有会话 JSON，保留逐条损坏警告、删除等待及本机头像恢复。
import 'dart:io';

import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';
import 'chat_session_file_store.dart';
import 'chat_session_mapper.dart';
import 'chat_session_portrait_resolver.dart';

/// 始终以已提交 JSON 为准，不重写旧版本，也不将临时文件当作会话。
final class ChatSessionJsonReader {
  const ChatSessionJsonReader(this.store);

  final ChatSessionFileStore store;

  /// 调用方提供共享删除队列的等待入口，避免读到尚未完成回收的会话。
  Future<ChatSessionsLoadResult> loadAll(
    Directory documents, {
    required Future<void> Function(File file) waitForDeletion,
  }) async {
    final root = await store.root(documents, create: false);
    if (root == null) {
      return ChatSessionsLoadResult(sessions: const []);
    }
    final sessions = <ChatSessionSnapshot>[];
    var unreadable = false;
    await for (final entry in root.list(followLinks: false)) {
      final name = store.entryName(entry);
      if (!name.endsWith('.json')) continue;
      final id = name.substring(0, name.length - 5);
      if (!ChatSessionMapper.isSafeId(id) || entry is! File) {
        unreadable = true;
        continue;
      }
      try {
        await waitForDeletion(entry);
        await store.checkRoot(root);
        if (await store.childType(root, name) ==
            FileSystemEntityType.notFound) {
          continue;
        }
        final snapshot = ChatSessionMapper.decode(
          await store.read(entry),
          fileId: id,
        );
        sessions.add(await restoreChatSessionPortrait(snapshot, documents));
      } on ChatSessionFailure {
        unreadable = true;
      } on FileSystemException {
        unreadable = true;
      }
    }
    // 目录自身失败不能伪装成部分成功，更不能变成空历史。
    await store.checkRoot(root);
    sessions.sort((a, b) {
      final order = b.updatedAt.compareTo(a.updatedAt);
      return order == 0 ? a.id.compareTo(b.id) : order;
    });
    return ChatSessionsLoadResult(
      sessions: sessions,
      hasUnreadableRecords: unreadable,
    );
  }
}
