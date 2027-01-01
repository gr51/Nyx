// 持有人设库并协调读取、保存、删除与默认设置，页面不直接接触存储。
import 'package:flutter/foundation.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/repositories/persona_exchange_repository.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_library.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';

String personaIssueMessage(PersonaIssue issue, [NyxStrings? s]) => switch (issue) {
  PersonaIssue.load => s?.text('无法读取人设，请重试。', 'Unable to load personas. Please retry.') ?? '无法读取人设，请重试。',
  PersonaIssue.save => s?.text('无法保存人设，请重试。', 'Unable to save persona. Please retry.') ?? '无法保存人设，请重试。',
  PersonaIssue.corrupt => s?.text('人设文件损坏，原文件未改动。', 'Persona file is corrupted. Original file was left untouched.') ?? '人设文件损坏，原文件未改动。',
  PersonaIssue.unsupported => s?.text('人设文件版本不受支持，原文件未改动。', 'Persona file version is unsupported. Original file was left untouched.') ?? '人设文件版本不受支持，原文件未改动。',
  PersonaIssue.invalid => s?.text('人设内容不符合要求。', 'Persona content does not meet requirements.') ?? '人设内容不符合要求。',
  PersonaIssue.tooLarge => s?.text('人设数量或内容超出限制。', 'Persona count or content exceeds the limit.') ?? '人设数量或内容超出限制。',
  PersonaIssue.conflict => s?.text('人设已在别处变更，请重新读取。', 'Personas were modified elsewhere. Please reload.') ?? '人设已在别处变更，请重新读取。',
};

final class PersonasViewModel extends ChangeNotifier {
  PersonasViewModel(this.repository, {this.exchange});

  final PersonaRepository repository;
  final PersonaExchangeRepository? exchange;
  PersonaImportPreview? preview;
  String? exchangeFailure;
  PersonaLibrary? _importBase;
  PersonaLibrary? _importNext;

  Future<void> pickImport() async {
    if (busy || _disposed || library == null || exchange == null || preview != null) return;
    busy = true;
    exchangeFailure = null;
    notifyListeners();
    try {
      final result = await exchange!.pick();
      if (_disposed) return;
      preview = result;
      _importBase = library;
      _importNext = null;
    } on PersonaExchangeException catch (error) { exchangeFailure = error.message; }
      on Exception { exchangeFailure = '无法读取人设文件。'; }
    finally { busy = false; if (!_disposed) notifyListeners(); }
  }

  void cancelImport() {
    if (busy || _disposed) return;
    preview = null; _importBase = null; _importNext = null;
    notifyListeners();
  }

  Future<bool> confirmImport() async {
    final imported = preview;
    final current = _importBase;
    if (busy || _disposed || imported == null || current == null) return false;
    final success = await _perform(() {
      if (imported.personas.length > PersonaLimits.personas - current.personas.length) {
        throw const PersonaException(PersonaIssue.tooLarge);
      }
      if (_importNext == null) {
        final used = current.personas.map((persona) => persona.id).toSet();
        final added = <Persona>[];
        for (final draft in imported.personas) {
          var id = newOpaqueId();
          while (!used.add(id)) { id = newOpaqueId(); }
          added.add(Persona(id: id, name: draft.name, description: draft.description,
            placement: draft.placement, depth: draft.depth, role: draft.role));
        }
        _importNext = PersonaLibrary(personas: [...current.personas, ...added],
          defaultPersonaId: current.defaultPersonaId, revision: current.revision);
      }
      return repository.save(_importNext!);
    }, PersonaIssue.save);
    if (success && !_disposed) cancelImport();
    return success && !_disposed;
  }

  Future<void> exportPersonas([Persona? persona]) async {
    final current = library;
    if (busy || _disposed || preview != null || exchange == null || current == null) return;
    final values = persona == null ? current.personas : [persona];
    if (values.isEmpty) return;
    busy = true; exchangeFailure = null; notifyListeners();
    try { await exchange!.export(values); }
    on PersonaExchangeException catch (error) { exchangeFailure = error.message; }
    on Exception { exchangeFailure = '无法导出人设。'; }
    finally { busy = false; if (!_disposed) notifyListeners(); }
  }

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
        preview == null &&
        library.personas.length < PersonaLimits.personas;
  }

  Future<bool> load() => preview != null
      ? Future.value(false)
      : _perform(repository.load, PersonaIssue.load);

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
    if (current == null || preview != null) return Future.value(false);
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
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
