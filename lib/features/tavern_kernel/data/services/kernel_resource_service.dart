// 从真实仓储和固定会话引用提供资源只读分派及同步公开层所需快照。
import 'package:nyx/features/chat_resources/data/services/st_preset_context.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';

import 'kernel_host_bridge.dart';
import 'kernel_protocol.dart';
import 'kernel_resource_dto_mapper.dart';

/// One instance per admitted renderer/session. The adapter still owns frame,
/// negotiated feature and grant checks. No repository write method is called.
final class KernelResourceService {
  KernelResourceService({
    required this.catalog,
    required this.characters,
    required this.personas,
    required this.currentSession,
    bool Function()? isCurrent,
  }) : _sessionId = currentSession()?.id, _isCurrent = isCurrent;

  final ResourceCatalogRepository catalog;
  final CharacterRepository characters;
  final PersonaRepository personas;
  final ChatSessionSnapshot? Function() currentSession;
  final String? _sessionId;
  final bool Function()? _isCurrent;

  static const feature = 'resources.read.v1';
  static const methods = {
    'resource.snapshot', 'worldbook.names', 'worldbook.entries',
    'worldbook.chatName',
    'character.get', 'persona.get', 'preset.get', 'session.resources',
  };

  /// A detached, bounded DTO. Install under the JS resource cache, not under
  /// the chat/variable snapshot (which has a separate schema and revision).
  Future<Map<String, Object?>> snapshot({required KernelWriteLease lease}) async {
    final session = checkedSession(lease);
    final resources = await catalog.read();
    checkUnchanged(session, lease);
    final cards = await characters.loadImported();
    checkUnchanged(session, lease);
    final library = await personas.load();
    checkUnchanged(session, lease);
    final currentPersona = library.resolve(session.personaId);
    final selectedId = _presetId(session.resources, resources);
    final selected = resources.presets.where((item) => item.id == selectedId);
    final loaded = selected.length == 1 ? selected.single : null;
    // No catalog selection uses the app's real standard prompt layout. A
    // dangling selected ID is not silently replaced by that standard layout.
    final inUse = loaded == null
        ? (selectedId == null ? standardPreset : null)
        : selectStPresetCharacter(loaded, characterId: session.character.id);
    final reference = _sessionResources(session, resources);
    return KernelProtocol.object({
      'sessionId': session.id,
      'sessionRevision': session.revision,
      'catalogRevision': resources.revision,
      'personaRevision': library.revision,
      'worldbookNames': [for (final book in resources.worldbooks) book.name],
      'characters': [
        for (final card in cards) {'key': card.id, 'name': card.name},
      ],
      // Character bodies are asynchronous in TH; fetch them on demand rather
      // than duplicating every card in the synchronous resource snapshot.
      'currentCharacter': {'key': session.character.id, 'name': session.character.name},
      'personas': [
        for (final persona in library.personas)
          {
            'key': persona.id,
            'name': persona.name,
            'value': KernelResourceDtoMapper.persona(
              persona, isDefault: library.defaultPersonaId == persona.id,
            ),
          },
      ],
      'currentPersonaKey': currentPersona?.id,
      'presets': [
        for (final preset in resources.presets)
          {
            'key': preset.id,
            'name': preset.name,
            'value': KernelResourceDtoMapper.preset(preset),
          },
      ],
      'loadedPresetName': loaded?.name,
      // This is a session view, never a write-back to the shared preset.
      'inUsePreset': inUse == null ? null : KernelResourceDtoMapper.preset(
        inUse.copyWith(sampling: session.samplingOverrides.apply(inUse.sampling)),
      ),
      'chatWorldbook': _chatWorldbook(session, resources),
      'sessionResources': reference,
      'macros': {
        'char': session.character.name,
        'user': currentPersona?.name ?? 'User',
        'persona': currentPersona?.description ?? '',
        'description': session.characterOverrides.description ?? session.character.description,
        'personality': session.characterOverrides.personality ?? session.character.personality,
        'scenario': session.characterOverrides.scenario ?? session.character.scenario,
        'charprompt': session.character.systemPrompt,
        'charinstruction': session.character.postHistoryInstructions,
        'mesexamplesraw': session.character.messageExample,
        'chardepthprompt': session.character.depthPrompt?.prompt ?? '',
        'creatornotes': session.character.creatorNotes,
        'greeting': session.opening,
        'charversion': session.character.characterVersion,
      },
      'supportedFields': {
        'character': ['version', 'creator', 'creator_notes', 'description', 'first_messages'],
        'persona': ['name', 'description', 'position', 'depth', 'role', 'is_default'],
        'presetSettings': ['temperature', 'top_p', 'frequency_penalty',
          'presence_penalty', 'max_completion_tokens', 'squash_system_messages'],
      },
      'unavailable': [
        'globalWorldbooks', 'characterWorldbookBindings', 'characterAvatarIds',
        'personaAvatars', 'personaConnections', 'presetUnsupportedFields',
      ],
    });
  }

  Future<Map<String, Object?>> dispatch(
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) async {
    try {
      if (!methods.contains(method)) {
        KernelProtocol.fail(KernelError.unavailable);
      }
      final named = const {
        'worldbook.entries', 'worldbook.characterNames', 'worldbook.chatName',
        'character.get', 'persona.get', 'preset.get',
      }.contains(method);
      KernelProtocol.keys(params, named ? {'name'} : const {});
      final name = named ? _name(params['name']) : null;
      final session = checkedSession(lease);
      if (method == 'worldbook.globalNames' || method == 'worldbook.characterNames') {
        // Session selection is NOT ST's global or character binding storage.
        KernelProtocol.fail(KernelError.unavailable);
      }
      if (method == 'worldbook.names' || method == 'worldbook.entries' ||
          method == 'worldbook.chatName' || method == 'session.resources') {
        final resources = await catalog.read();
        checkUnchanged(session, lease);
        final Map<String, Object?> result;
        switch (method) {
          case 'worldbook.names':
            result = {'names': [for (final book in resources.worldbooks) book.name]};
          case 'worldbook.entries':
            final books = resources.worldbooks.where((book) => book.name == name);
            if (books.length != 1) { KernelProtocol.fail(KernelError.unavailable); }
            result = {'entries': KernelResourceDtoMapper.worldbookEntries(books.single)};
          case 'worldbook.chatName':
            if (name != 'current') { KernelProtocol.fail(KernelError.invalid); }
            final value = _chatWorldbook(session, resources);
            if (value['available'] != true) { KernelProtocol.fail(KernelError.unavailable); }
            result = {'name': value['name']};
          default:
            result = {'resources': _sessionResources(session, resources)};
        }
        return KernelProtocol.object(result);
      }
      if (method == 'character.get') {
        final CharacterCard card;
        if (name == 'current') {
          card = session.character;
        } else {
          final cards = await characters.loadImported();
          checkUnchanged(session, lease);
          final matches = cards.where((card) => card.name == name);
          if (matches.length != 1) { KernelProtocol.fail(KernelError.unavailable); }
          card = matches.single;
        }
        return KernelProtocol.object({'character': KernelResourceDtoMapper.character(card)});
      }
      final state = await snapshot(lease: lease);
      if (method == 'resource.snapshot') { return {'snapshot': state}; }
      if (method == 'persona.get') {
        final all = (state['personas'] as List).cast<Map<String, Object?>>();
        final selected = all.where((item) => name == 'current'
            ? item['key'] == state['currentPersonaKey']
            : (item['name'] as String).toLowerCase() == name!.toLowerCase());
        if (selected.length != 1) { KernelProtocol.fail(KernelError.unavailable); }
        return {'persona': selected.single['value']};
      }
      if (name == 'in_use') {
        final value = state['inUsePreset'];
        if (value == null) { KernelProtocol.fail(KernelError.unavailable); }
        return {'preset': value};
      }
      final matches = (state['presets'] as List).cast<Map<String, Object?>>()
          .where((item) => item['name'] == name);
      if (matches.length != 1) { KernelProtocol.fail(KernelError.unavailable); }
      return {'preset': matches.single['value']};
    } on KernelFailure {
      rethrow;
    } catch (_) {
      // Do not send exception text (paths, source documents, or credentials).
      KernelProtocol.fail(KernelError.unavailable);
    }
  }

  ChatSessionSnapshot checkedSession(KernelWriteLease lease) {
    lease.check();
    if (!(_isCurrent?.call() ?? true)) KernelProtocol.fail(KernelError.stale);
    final session = currentSession();
    if (session == null || _sessionId == null || session.id != _sessionId) {
      KernelProtocol.fail(KernelError.stale);
    }
    return session;
  }

  void checkUnchanged(ChatSessionSnapshot before, KernelWriteLease lease) {
    final current = checkedSession(lease);
    // Draft edits and streaming text do not change the resource view.
    if (current.resources != before.resources ||
        current.personaId != before.personaId ||
        current.character.id != before.character.id ||
        current.characterOverrides != before.characterOverrides ||
        current.samplingOverrides != before.samplingOverrides ||
        current.opening != before.opening) {
      KernelProtocol.fail(KernelError.stale);
    }
  }

  static String? _presetId(ChatResourceSelection selection, ResourceCatalogSnapshot catalog) =>
      switch (selection.presetMode) {
        ChatPresetMode.inherit => catalog.defaultPresetId,
        ChatPresetMode.none => null,
        ChatPresetMode.selected => selection.presetId,
      };

  static Map<String, Object?> _chatWorldbook(
    ChatSessionSnapshot session, ResourceCatalogSnapshot catalog,
  ) {
    final ids = session.resources.worldbookIds;
    if (ids.isEmpty) { return {'available': true, 'name': null}; }
    if (ids.length != 1) { return {'available': false, 'name': null}; }
    final matches = catalog.worldbooks.where((book) => book.id == ids.single);
    if (matches.length != 1) { return {'available': false, 'name': null}; }
    return {'available': true, 'name': matches.single.name};
  }

  static Map<String, Object?> _sessionResources(
    ChatSessionSnapshot session, ResourceCatalogSnapshot catalog,
  ) => {
    'presetMode': session.resources.presetMode.name,
    'preset': _reference(catalog.presets, _presetId(session.resources, catalog)),
    'characterWorldbook': _reference(catalog.worldbooks, session.resources.characterWorldbookId),
    'worldbooks': [for (final id in session.resources.worldbookIds) _reference(catalog.worldbooks, id)],
    'regexRules': [for (final id in session.resources.regexRuleIds) _reference(catalog.regexRules, id)],
    'quickPhrases': [for (final id in session.resources.quickPhraseIds) _reference(catalog.quickPhrases, id)],
  };

  static Map<String, Object?>? _reference(List<CatalogResource> entries, String? id) {
    if (id == null) { return null; }
    for (final entry in entries) {
      if (entry.id == id) {
        return {'id': id, 'name': entry.name, 'revision': entry.revision, 'available': true};
      }
    }
    return {'id': id, 'available': false};
  }

  static String _name(Object? value) {
    if (value is! String || value.isEmpty) { KernelProtocol.fail(KernelError.invalid); }
    KernelProtocol.copyJson(value);
    return value;
  }
}
