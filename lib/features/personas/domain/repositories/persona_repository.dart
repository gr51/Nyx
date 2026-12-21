// 约定人设库读写与修订冲突的边界，不向调用方泄漏文档内容或路径。
import '../models/persona_library.dart';

enum PersonaIssue {
  load,
  save,
  corrupt,
  unsupported,
  invalid,
  tooLarge,
  conflict,
}

final class PersonaException implements Exception {
  const PersonaException(this.issue);

  final PersonaIssue issue;

  @override
  String toString() => 'PersonaException(${issue.name})';
}

abstract interface class PersonaRepository {
  /// An empty library when nothing has been saved yet.
  Future<PersonaLibrary> load();

  /// Stores [library] as a whole and returns it with its new revision.
  ///
  /// Fails with [PersonaIssue.conflict] when the stored library is no longer
  /// at [PersonaLibrary.revision], so an old screen never overwrites newer
  /// edits.
  Future<PersonaLibrary> save(PersonaLibrary library);

  /// Publishes only while the host activation is current at the file replace gate.
  Future<PersonaLibrary> saveGuarded(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  }) => Future.error(const PersonaException(PersonaIssue.unsupported));
}
