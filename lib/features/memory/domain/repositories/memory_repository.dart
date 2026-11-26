// 声明全局记忆默认设置与会话记忆条目的持久化边界。
import '../models/memory_entry.dart';
import '../models/memory_settings.dart';

abstract interface class MemoryRepository {
  Future<MemorySettings> loadSettings();
  Future<void> saveSettings(MemorySettings settings);
  Future<List<MemoryEntry>> loadEntries(String sessionId);
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries);
}
