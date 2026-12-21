// 声明会话卡片键值存储边界，读取失败必须抛错，不能以空镜像替代权威数据。
abstract interface class CardStorageRepository {
  Future<Map<String, String>> readAll(String sessionId);

  Future<void> setItem(String sessionId, String key, String value);

  Future<void> removeItem(String sessionId, String key);

  Future<void> clear(String sessionId);
}
