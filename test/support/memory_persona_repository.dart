// 提供可控失败与修订冲突的内存人设库替身，不访问平台文件。
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

final class MemoryPersonaRepository implements PersonaRepository {
  MemoryPersonaRepository([PersonaLibrary? library])
    : library = library ?? PersonaLibrary();

  PersonaLibrary library;
  PersonaIssue? loadFailure;
  PersonaIssue? saveFailure;
  int loads = 0;
  int saves = 0;

  @override
  Future<PersonaLibrary> load() async {
    loads++;
    if (loadFailure case final issue?) throw PersonaException(issue);
    return library;
  }

  @override
  Future<PersonaLibrary> save(PersonaLibrary next) async {
    saves++;
    if (saveFailure case final issue?) throw PersonaException(issue);
    if (next.revision != library.revision) {
      throw const PersonaException(PersonaIssue.conflict);
    }
    return library = next.withRevision(library.revision + 1);
  }
}
