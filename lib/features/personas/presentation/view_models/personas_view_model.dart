// 持有人设库并协调读取、保存、删除与默认设置，页面不直接接触存储。
import 'package:flutter/foundation.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_library.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';

String personaIssueMessage(PersonaIssue issue) => switch (issue) {
  PersonaIssue.load => '无法读取人设，请重试。',
  PersonaIssue.save => '无法保存人设，请重试。',
  PersonaIssue.corrupt => '人设文件损坏，原文件未改动。',
  PersonaIssue.unsupported => '人设文件版本不受支持，原文件未改动。',
  PersonaIssue.invalid => '人设内容不符合要求。',
  PersonaIssue.tooLarge => '人设数量或内容超出限制。',
  PersonaIssue.conflict => '人设已在别处变更，请重新读取。',
};

final class PersonasViewModel extends ChangeNotifier {
  PersonasViewModel(this.repository);

  final PersonaRepository repository;

  /// Null until the first successful read.
  PersonaLibrary? library;

  /// Why the latest operation failed. [library] keeps the last good state.
  PersonaIssue? failure;
  bool busy = false;
  bool _disposed = false;

  bool get canAdd {
    final library = this.library;
    return library != null &&
        !busy &&
        library.personas.length < PersonaLimits.personas;
  }

  Future<bool> load() => _perform(repository.load, PersonaIssue.load);

  /// Drops a failure the user has already been shown elsewhere.
  void acknowledgeFailure() {
    if (failure == null || library == null || busy) return;
    failure = null;
    notifyListeners();
  }

  /// Adds or replaces [persona]. The first persona becomes the default, so
  /// creating one takes effect without a second step.
  Future<bool> save(Persona persona) => _change((library) {
    final next = library.withPersona(persona);
    return library.personas.isEmpty ? next.withDefault(persona.id) : next;
  });

  Future<bool> delete(String id) => _change((library) => library.without(id));

  /// Makes [id] the persona of every conversation without its own choice;
  /// null leaves those conversations without a persona.
  Future<bool> setDefault(String? id) =>
      _change((library) => library.withDefault(id));

  Future<bool> _change(PersonaLibrary Function(PersonaLibrary) change) {
    final current = library;
    if (current == null) return Future.value(false);
    return _perform(() => repository.save(change(current)), PersonaIssue.save);
  }

  Future<bool> _perform(
    Future<PersonaLibrary> Function() operation,
    PersonaIssue fallback,
  ) async {
    if (busy || _disposed) return false;
    busy = true;
    failure = null;
    notifyListeners();
    try {
      final value = await operation();
      if (!_disposed) library = value;
      return true;
    } on PersonaException catch (error) {
      if (!_disposed) failure = error.issue;
      return false;
    } catch (_) {
      if (!_disposed) failure = fallback;
      return false;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
