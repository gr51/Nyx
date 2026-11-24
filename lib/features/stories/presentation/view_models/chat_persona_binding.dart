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

  void apply(Iterable<ChatSession> sessions) {
    for (final session in sessions) {
      session.persona = library.resolve(session.personaId);
    }
  }
}
