// 把人设库作为单个本地文档读写，以修订号拒绝过期界面覆盖较新的修改。
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/persona_library.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';
import '../services/persona_library_mapper.dart';

final class LocalPersonaRepository implements PersonaRepository {
  const LocalPersonaRepository({
    this.file = const AtomicDocumentFile(
      fileName: fileName,
      maxBytes: PersonaLibraryMapper.maxBytes,
    ),
  });

  static const fileName = 'nyx-personas.json';
  final AtomicDocumentFile file;

  @override
  Future<PersonaLibrary> load() => _guard(PersonaIssue.load, () async {
    final bytes = await file.read();
    return bytes == null
        ? PersonaLibrary()
        : PersonaLibraryMapper.decode(bytes);
  });

  @override
  Future<PersonaLibrary> save(PersonaLibrary library) =>
      saveGuarded(library, isCurrent: () => true);

  @override
  Future<PersonaLibrary> saveGuarded(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  }) => _guard(PersonaIssue.save, () async {
        if (!isCurrent()) throw const PersonaException(PersonaIssue.conflict);
        PersonaLibraryMapper.validate(library);
        final before = await file.read();
        final current = before == null
            ? PersonaLibrary()
            : PersonaLibraryMapper.decode(before);
        if (current.revision != library.revision) {
          throw const PersonaException(PersonaIssue.conflict);
        }
        if (current.revision >= PersonaLimits.revision) {
          throw const PersonaException(PersonaIssue.tooLarge);
        }
        final next = library.withRevision(current.revision + 1);
        await file.replace(
          expected: before,
          next: PersonaLibraryMapper.encode(next),
          isCurrent: isCurrent,
        );
        return next;
      });

  Future<T> _guard<T>(
    PersonaIssue fallback,
    Future<T> Function() action,
  ) async {
    try {
      return await file.exclusive(action);
    } on PersonaException {
      rethrow;
    } on DocumentTooLargeException {
      throw const PersonaException(PersonaIssue.tooLarge);
    } on DocumentConflictException {
      throw const PersonaException(PersonaIssue.conflict);
    } catch (_) {
      // Paths and platform diagnostics stay out of what the UI can show.
      throw PersonaException(fallback);
    }
  }
}
