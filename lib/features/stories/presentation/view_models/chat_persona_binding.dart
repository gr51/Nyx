// 缓存人设库，并把每个会话的人设引用解析成当前生效的人设。
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

import '../../domain/models/chat_session.dart';

final class ChatPersonaBinding {
  ChatPersonaBinding(this.repository);

  /// Null when personas are not available; every session then has none.
  final PersonaRepository? repository;

  PersonaLibrary library = PersonaLibrary();

  /// Whether the last read failed. [library] then still holds the last good
  /// one, which is fine to show but not to send with.
  bool failed = false;
  int _reads = 0;

  /// Reads the library again. Returns false when it cannot be read.
  Future<bool> refresh() async {
    final repository = this.repository;
    if (repository == null) return true;
    final read = ++_reads;
    try {
      final loaded = await repository.load();
      // A slower, older read must not replace the result of a newer one.
      if (read == _reads) {
        library = loaded;
        failed = false;
      }
      return true;
    } catch (_) {
      if (read == _reads) failed = true;
      return false;
    }
  }

  /// Reads the library again and reports whether any visible state changed.
  Future<bool> refreshIfChanged() async {
    final previousLibrary = library;
    final previousFailed = failed;
    await refresh();
    return failed != previousFailed ||
        library.revision != previousLibrary.revision ||
        library.defaultPersonaId != previousLibrary.defaultPersonaId ||
        library.personas.length != previousLibrary.personas.length;
  }

  bool apply(Iterable<ChatSession> sessions) {
    var changed = false;
    for (final session in sessions) {
      final resolved = library.resolve(session.personaId);
      if (session.persona != resolved) {
        session.persona = resolved;
        changed = true;
      }
    }
    return changed;
  }
}
