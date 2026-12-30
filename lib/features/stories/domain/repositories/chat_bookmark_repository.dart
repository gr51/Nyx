// 定义仅按会话稳定身份读取和增减书签的独立存储接口。
import '../models/chat_bookmark.dart';

abstract interface class ChatBookmarkRepository {
  Future<List<ChatBookmark>> load(String sessionId);
  Future<List<ChatBookmark>> set(ChatBookmark bookmark, {required bool added});
}
