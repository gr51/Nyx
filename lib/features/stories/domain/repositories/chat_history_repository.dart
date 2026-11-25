// 声明会话列表侧车元数据的独立读写与并发保护契约。
import '../models/chat_history_organization.dart';

abstract interface class ChatHistoryRepository {
  Future<ChatHistoryOrganization> loadOrganization();
  Future<void> saveOrganization({
    required ChatHistoryOrganization expected,
    required ChatHistoryOrganization next,
  });
}
