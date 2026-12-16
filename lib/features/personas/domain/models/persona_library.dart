// 保存全部人设与默认人设的不可变快照，并解析会话引用到实际人设。
import 'persona.dart';

final class PersonaLibrary {
  PersonaLibrary({
    List<Persona> personas = const [],
    this.defaultPersonaId,
    this.revision = 0,
  }) : personas = List.unmodifiable(personas);

  final List<Persona> personas;

  /// Used by every conversation that has not chosen a persona of its own.
  final String? defaultPersonaId;

  /// Assigned by the repository; a save names the revision it started from.
  final int revision;

  Persona? find(String? id) {
    if (id == null) return null;
    for (final persona in personas) {
      if (persona.id == id) return persona;
    }
    return null;
  }

  Persona? get defaultPersona => find(defaultPersonaId);

  /// The persona a conversation speaks as: its own choice while that still
  /// exists, otherwise the default, otherwise none.
  Persona? resolve(String? personaId) => find(personaId) ?? defaultPersona;

  /// Adds [persona], or replaces the one with the same id in place.
  PersonaLibrary withPersona(Persona persona) {
    final next = List<Persona>.of(personas);
    final index = next.indexWhere((existing) => existing.id == persona.id);
    if (index < 0) {
      next.add(persona);
    } else {
      next[index] = persona;
    }
    return _copy(personas: next, defaultPersonaId: defaultPersonaId);
  }

  /// Removes a persona; a default pointing at it is cleared.
  PersonaLibrary without(String id) => _copy(
    personas: [
      for (final persona in personas)
        if (persona.id != id) persona,
    ],
    defaultPersonaId: defaultPersonaId == id ? null : defaultPersonaId,
  );

  PersonaLibrary withDefault(String? id) =>
      _copy(personas: personas, defaultPersonaId: id);

  PersonaLibrary withRevision(int value) => PersonaLibrary(
    personas: personas,
    defaultPersonaId: defaultPersonaId,
    revision: value,
  );

  PersonaLibrary _copy({
    required List<Persona> personas,
    required String? defaultPersonaId,
  }) => PersonaLibrary(
    personas: personas,
    defaultPersonaId: defaultPersonaId,
    revision: revision,
  );
}
