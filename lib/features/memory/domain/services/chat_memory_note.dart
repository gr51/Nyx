// 只读取当前会话的长期记忆及其有效注入设置，无法使用时略过备注。
import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart'
    show DepthNote;

import '../repositories/memory_repository.dart';
import 'memory_injector.dart';

Future<DepthNote?> loadChatMemoryNote(
  MemoryRepository? repository,
  String sessionId,
) async {
  if (repository == null || !isValidMemorySessionId(sessionId)) return null;

  try {
    final session = repository is SessionMemoryRepository
        ? await repository.loadSessionMemory(sessionId)
        : null;
    if (session?.entries.isEmpty == true) return null;
    final settings =
        session?.injectionSettings?.toMemorySettings() ??
        await repository.loadSettings();
    if (!settings.isValid || !settings.longTermEnabled || settings.capacity == 0) {
      return null;
    }
    final entries = session?.entries ?? await repository.loadEntries(sessionId);
    return const MemoryInjector().build(settings, entries);
  } catch (_) {
    // 记忆不可用时，不影响聊天请求，也不借用其他会话的数据。
    return null;
  }
}
