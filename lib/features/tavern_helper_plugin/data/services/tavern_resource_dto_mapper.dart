// 将 Nyx 实际资源字段映射为 Tavern Helper 公开只读 DTO。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_document.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_fields.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';

import 'tavern_protocol.dart';
import 'tavern_lorebook_settings.dart';

abstract final class TavernResourceDtoMapper {
  /// 酒馆扫描模式与当前会话覆盖分开映射，字符预算保持原单位。
  static Map<String, Object?> lorebookSettings(
    ChatWorldbookSettings settings,
  ) => TavernLorebookSettings.snapshot(settings);

  /// Imported numeric UIDs are retained. Native entries get book-local numeric
  /// projection IDs, as in ST export; these are not writable Nyx identities.
  static List<Map<String, Object?>> worldbookEntries(Worldbook book) {
    final ids = <int?>[];
    final reserved = <int>{};
    for (final entry in book.entries) {
      final document = entry.compatibility.document;
      final raw = document == null ? null : readWorldbookDocument(document);
      final candidate =
          raw?['uid'] ??
          raw?['id'] ??
          int.tryParse(entry.compatibility.sourceKey ?? '');
      final int? uid;
      if (candidate == null) {
        uid = null;
      } else if (candidate is int &&
          candidate >= 0 &&
          candidate <= 9007199254740991 &&
          reserved.add(candidate)) {
        uid = candidate;
      } else {
        TavernProtocol.fail(TavernError.unavailable);
      }
      ids.add(uid);
    }
    var next = 0;
    int freshUid() {
      while (reserved.contains(next)) {
        next++;
      }
      reserved.add(next);
      return next++;
    }

    return [
      for (final (index, entry) in book.entries.indexed)
        _worldbookEntry(entry, ids[index] ?? freshUid()),
    ];
  }

  static Map<String, Object?> character(CharacterCard card) => {
    'version': card.characterVersion,
    'creator': card.creator,
    'creator_notes': card.creatorNotes,
    'description': card.description,
    'first_messages': [card.openingMessage, ...card.alternateGreetings],
  };

  // Avatar, lorebook and connections are absent from Nyx's persona model.
  static Map<String, Object?> persona(
    Persona value, {
    required bool isDefault,
  }) => {
    'name': value.name,
    'description': value.description,
    'position': switch (value.placement) {
      PersonaPlacement.inPrompt => 0,
      PersonaPlacement.atDepth => 4,
      PersonaPlacement.none => 9,
    },
    'depth': value.depth,
    'role': switch (value.role) {
      PromptRole.system => 0,
      PromptRole.user => 1,
      PromptRole.assistant => 2,
    },
    'is_default': isDefault,
  };

  static Map<String, Object?> preset(Preset value) {
    final source = value.stSource;
    final identifiers = source == null
        ? const <String, String>{}
        : StPresetDocument.baseline(source).identifiers;
    final SamplingParameters sampling = value.sampling;
    final settings = <String, Object?>{
      if (sampling.temperature != null) 'temperature': sampling.temperature,
      if (sampling.topP != null) 'top_p': sampling.topP,
      if (sampling.frequencyPenalty != null)
        'frequency_penalty': sampling.frequencyPenalty,
      if (sampling.presencePenalty != null)
        'presence_penalty': sampling.presencePenalty,
      if (sampling.maxTokens != null)
        'max_completion_tokens': sampling.maxTokens,
      'squash_system_messages': value.squashSystemMessages,
    };
    return {
      'settings': settings,
      'prompts': [
        for (final prompt in value.prompts)
          _presetPrompt(
            prompt,
            identifiers[prompt.id] ??
                stPresetIdentifiers[prompt.slot] ??
                prompt.id,
          ),
      ],
      // Imported unused/unsupported prompt definitions are archival data, not
      // the executable projection. Do not pretend they form an empty list.
      if (source == null) 'prompts_unused': const <Map<String, Object?>>[],
    };
  }

  static Map<String, Object?> _presetPrompt(PresetPrompt prompt, String id) => {
    'id': id,
    'name': prompt.name,
    'enabled': prompt.enabled,
    'role': _role(prompt.role),
    if (prompt.hasContent) 'content': prompt.content,
    if (!const {'main', 'nsfw', 'jailbreak', 'enhanceDefinitions'}.contains(id))
      'position': prompt.depth == null
          ? {'type': 'relative'}
          : {'type': 'in_chat', 'depth': prompt.depth, 'order': prompt.order},
  };

  static Map<String, Object?> _worldbookEntry(WorldbookEntry entry, int uid) {
    final position = _position(entry);
    final compatibility = entry.compatibility;
    final delayUntil = entry.delayUntilRecursion
        ? compatibility.recursionDelayLevel ?? 1
        : null;
    return {
      'uid': uid,
      'name': entry.name,
      'enabled': entry.enabled,
      'strategy': {
        'type': entry.constant
            ? 'constant'
            : compatibility.vectorized
            ? 'vectorized'
            : 'selective',
        'keys': entry.keys,
        'keys_secondary': {
          'logic': switch (entry.logic) {
            WorldbookKeyLogic.andAny => 'and_any',
            WorldbookKeyLogic.andAll => 'and_all',
            WorldbookKeyLogic.notAll => 'not_all',
            WorldbookKeyLogic.notAny => 'not_any',
          },
          'keys': entry.secondaryKeys,
        },
        'scan_depth': entry.scanDepth ?? 'same_as_global',
      },
      'position': {
        'type': position,
        'role': _role(entry.role),
        'depth': entry.depth,
        'order': entry.order,
      },
      'content': entry.content,
      'probability': compatibility.useProbability ? entry.probability : 100,
      'recursion': {
        'prevent_incoming': entry.excludeRecursion,
        'prevent_outgoing': entry.preventRecursion,
        'delay_until': delayUntil,
      },
      'effect': {
        'sticky': (entry.sticky ?? 0) > 0 ? entry.sticky : null,
        'cooldown': (entry.cooldown ?? 0) > 0 ? entry.cooldown : null,
        'delay': (entry.delay ?? 0) > 0 ? entry.delay : null,
      },
    };
  }

  static String _position(WorldbookEntry entry) =>
      switch (entry.compatibility.position) {
        WorldbookExternalPosition.beforeAuthorNote => 'before_author_note',
        WorldbookExternalPosition.afterAuthorNote => 'after_author_note',
        WorldbookExternalPosition.outlet => 'outlet',
        WorldbookExternalPosition.unknown => _unsupportedPosition(),
        null => switch (entry.position) {
          WorldbookPosition.beforeCharacter => 'before_character_definition',
          WorldbookPosition.afterCharacter => 'after_character_definition',
          WorldbookPosition.examplesTop => 'before_example_messages',
          WorldbookPosition.examplesBottom => 'after_example_messages',
          WorldbookPosition.atDepth => 'at_depth',
        },
      };

  static Never _unsupportedPosition() =>
      TavernProtocol.fail(TavernError.unavailable);

  static String _role(PromptRole role) => switch (role) {
    PromptRole.system => 'system',
    PromptRole.user => 'user',
    PromptRole.assistant => 'assistant',
  };
}
