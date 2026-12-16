// 读取当前会话及可选角色的长期记忆与有效注入设置，无法使用时略过备注。
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart'
    show DepthNote;

import '../models/memory_entry.dart';
import '../repositories/memory_repository.dart';
import 'memory_injector.dart';

Future<DepthNote?> loadChatMemoryNote(
  MemoryRepository? repository,
  String sessionId, {
  String? characterId,
}) async {
  if (repository == null || !isValidMemorySessionId(sessionId)) return null;

  try {
    final session = repository is SessionMemoryRepository
        ? await repository.loadSessionMemory(sessionId)
        : null;
    List<MemoryEntry> characterEntries = const [];
    if (characterId != null &&
        isValidMemoryCharacterId(characterId) &&
        repository is CharacterMemoryRepository) {
      try {
        characterEntries = await repository.loadCharacterEntries(characterId);
      } catch (_) {
        // 角色跨会话记忆不可用时降级，不影响会话自身记忆与聊天请求。
      }
    }
    if (session?.entries.isEmpty == true && characterEntries.isEmpty) {
      return null;
    }
    final settings =
        session?.injectionSettings?.toMemorySettings() ??
        await repository.loadSettings();
    if (!settings.isValid ||
        !settings.longTermEnabled ||
        settings.capacity == 0) {
      return null;
    }
    final sessionEntries =
        session?.entries ?? await repository.loadEntries(sessionId);
    if (sessionEntries.isEmpty && characterEntries.isEmpty) return null;
    final combined = characterEntries.isEmpty
        ? sessionEntries
        : sessionEntries.isEmpty
        ? characterEntries
        : _mergeBounded(sessionEntries, characterEntries);
    return const MemoryInjector().build(settings, combined);
  } catch (_) {
    // 记忆不可用时，不影响聊天请求，也不借用其他会话的数据。
    return null;
  }
}

List<MemoryEntry> _mergeBounded(
  List<MemoryEntry> sessionEntries,
  List<MemoryEntry> characterEntries,
) {
  final merged = [...sessionEntries, ...characterEntries];
  if (merged.length <= MemoryInjector.maxEntries) {
    return merged;
  }
  merged.sort((left, right) {
    if (left.pinned != right.pinned) return left.pinned ? -1 : 1;
    return right.createdAt.compareTo(left.createdAt);
  });
  return merged.sublist(0, MemoryInjector.maxEntries);
}
