// 声明全局记忆默认值、会话条目与可选会话注入覆盖的持久化边界。
import '../models/memory_entry.dart';
import '../models/memory_settings.dart';

abstract interface class MemoryRepository {
  Future<MemorySettings> loadSettings();
  Future<void> saveSettings(MemorySettings settings);

  /// 只读取 [sessionId] 的条目，不回退到其他会话。
  Future<List<MemoryEntry>> loadEntries(String sessionId);
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries);
}

typedef SessionMemory = ({
  List<MemoryEntry> entries,
  MemoryInjectionSettings? injectionSettings,
});

/// 可选能力：读取同一份会话快照，修改注入设置时保留条目。
abstract interface class SessionMemoryRepository implements MemoryRepository {
  Future<SessionMemory> loadSessionMemory(String sessionId);

  /// 传入 null 删除会话快照，重新继承工坊默认值。
  Future<void> saveSessionInjectionSettings(
    String sessionId,
    MemoryInjectionSettings? settings,
  );
}

/// 可选能力：删除会话时同时删除该会话的记忆文档。
abstract interface class SessionMemoryDeletion {
  Future<void> deleteSessionMemory(String sessionId);
}

final _unsafeSessionId = RegExp(r'[\\/%?#:*"<>|\x00-\x1f\x7f]');

bool isValidMemorySessionId(String id) =>
    id.isNotEmpty &&
    id.length <= 256 &&
    id == id.trim() &&
    id != '.' &&
    id != '..' &&
    !_unsafeSessionId.hasMatch(id);
