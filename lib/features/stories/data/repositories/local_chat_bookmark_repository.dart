// 原子串行修改会话书签侧车，不覆盖未知或损坏文档。
import 'package:nyx/core/storage/atomic_document_file.dart';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/repositories/chat_bookmark_repository.dart';
import '../services/chat_bookmark_mapper.dart';
import '../services/chat_session_mapper.dart';

final class LocalChatBookmarkRepository implements ChatBookmarkRepository {
  const LocalChatBookmarkRepository({this.documentFactory});
  final AtomicDocumentFile Function(String fileName)? documentFactory;

  AtomicDocumentFile _document(String sessionId) {
    if (!ChatSessionMapper.isSafeId(sessionId)) throw const FormatException('Invalid session');
    final name = 'nyx-chat-bookmarks-v1-$sessionId.json';
    return documentFactory?.call(name) ?? AtomicDocumentFile(fileName: name, maxBytes: ChatBookmarkMapper.maxBytes);
  }

  @override
  Future<List<ChatBookmark>> load(String sessionId) {
    final document = _document(sessionId);
    return document.exclusive(() async => ChatBookmarkMapper.decode(await document.read(), sessionId));
  }

  @override
  Future<List<ChatBookmark>> set(ChatBookmark bookmark, {required bool added}) {
    ChatBookmarkMapper.check(bookmark);
    final document = _document(bookmark.sessionId);
    return document.exclusive(() async {
      final previous = await document.read();
      final bookmarks = ChatBookmarkMapper.decode(previous, bookmark.sessionId).toList();
      if (added && bookmarks.contains(bookmark) || !added && !bookmarks.contains(bookmark)) {
        return List<ChatBookmark>.unmodifiable(bookmarks);
      }
      bookmarks.remove(bookmark);
      if (added) bookmarks.add(bookmark);
      await document.replace(expected: previous,
        next: ChatBookmarkMapper.encode(bookmark.sessionId, bookmarks));
      return List<ChatBookmark>.unmodifiable(bookmarks);
    });
  }
}
