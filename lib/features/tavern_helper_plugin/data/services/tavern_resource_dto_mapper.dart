// 将 Nyx 实际资源字段映射为 Tavern Helper 公开只读 DTO。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_document.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_fields.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart'
    show checkPreset;
import 'package:nyx/features/chat_resources/domain/services/preset_order_projection.dart';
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
    'id': value.id,
    'avatar_id': value.avatarId,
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

  /// Converts the bounded Tavern Helper preset DTO back to Nyx's domain model.
  /// Unknown fields and unsupported nested values are rejected so a successful
  /// write never silently drops part of a caller's preset.
  static Preset fromPresetDto(
    Object? value, {
    required String id,
    required String fallbackName,
    required int revision,
    Preset? fallback,
    String? ownerId,
  }) {
    if (value is! Map<String, Object?>) throw const FormatException();
    if (!value.keys.every(
      const {'id', 'name', 'settings', 'prompts', 'prompts_unused'}.contains,
    )) {
      throw const FormatException();
    }
    final name = value['name'] ?? fallbackName;
    if (name is! String || name.isEmpty) throw const FormatException();
    final base = fallback ?? Preset(id: id, name: name, prompts: const []);
    var edited = base;
    if (value['prompts'] != null) {
      final identifiers = _presetIdentifiers(base);
      final existing = {
        for (final prompt in base.prompts)
          (identifiers[prompt.id] ??
                  stPresetIdentifiers[prompt.slot] ??
                  prompt.id):
              prompt,
      };
      final prompts = [
        for (final prompt in _prompts(value['prompts']))
          if (existing[prompt.id] case final previous?)
            previous.copyWith(
              name: prompt.name,
              role: prompt.role,
              content: prompt.content,
              enabled: prompt.enabled,
              depth: () => prompt.depth,
              order: prompt.order,
              cardOverride: prompt.cardOverride,
            )
          else
            prompt,
      ];
      edited = mergePresetEditorPrompts(
        base.copyWith(
          selectedPromptOrderId: () => presetOrderForOwner(base, ownerId)?.id,
        ),
        prompts,
      ).copyWith(selectedPromptOrderId: () => base.selectedPromptOrderId);
    }
    final unused = value['prompts_unused'];
    if (unused != null && (unused is! List || unused.isNotEmpty)) {
      throw const FormatException();
    }
    final settings = value['settings'];
    if (settings != null && settings is! Map<String, Object?>) {
      throw const FormatException();
    }
    final merged = <String, Object?>{
      if (settings is Map<String, Object?>) ...settings,
    };
    const supportedSettings = {
      'new_chat_prompt',
      'new_example_chat_prompt',
      'max_context',
      'max_completion_tokens',
      'temperature',
      'top_p',
      'frequency_penalty',
      'presence_penalty',
      'repetition_penalty',
      'min_p',
      'top_k',
      'seed',
      'stop',
      'stopping_strings',
      'squash_system_messages',
    };
    if (!merged.keys.every(supportedSettings.contains)) {
      throw const FormatException();
    }
    final sampling = SamplingParameters(
      temperature: _number(merged, 'temperature') ?? base.sampling.temperature,
      topP: _number(merged, 'top_p') ?? base.sampling.topP,
      frequencyPenalty:
          _number(merged, 'frequency_penalty') ??
          base.sampling.frequencyPenalty,
      presencePenalty:
          _number(merged, 'presence_penalty') ?? base.sampling.presencePenalty,
      maxTokens:
          _integer(merged, 'max_completion_tokens') ?? base.sampling.maxTokens,
      topK: _integer(merged, 'top_k') ?? base.sampling.topK,
      minP: _number(merged, 'min_p') ?? base.sampling.minP,
      repetitionPenalty:
          _number(merged, 'repetition_penalty') ??
          base.sampling.repetitionPenalty,
      seed: _integer(merged, 'seed') ?? base.sampling.seed,
      stop: _stops(merged, base.sampling.stop),
    );
    final contextTokens = _integer(merged, 'max_context') ?? base.contextTokens;
    final squash = merged['squash_system_messages'];
    if (squash != null && squash is! bool) throw const FormatException();
    final preset = Preset(
      id: id,
      name: name,
      revision: revision,
      prompts: edited.prompts,
      promptOrders: edited.promptOrders,
      defaultPromptOrderId: edited.defaultPromptOrderId,
      selectedPromptOrderId: edited.selectedPromptOrderId,
      sampling: sampling,
      contextTokens: contextTokens,
      newChatPrompt: _string(merged, 'new_chat_prompt') ?? base.newChatPrompt,
      newExampleChatPrompt:
          _string(merged, 'new_example_chat_prompt') ??
          base.newExampleChatPrompt,
      squashSystemMessages: squash as bool? ?? base.squashSystemMessages,
      stSource: base.stSource,
    );
    if (checkPreset(preset) != null) throw const FormatException();
    return preset;
  }

  static List<PresetPrompt> _prompts(Object? value) {
    if (value is! List) throw const FormatException();
    return [for (final item in value) _promptDto(item)];
  }

  static PresetPrompt _promptDto(Object? value) {
    if (value is! Map<String, Object?>) throw const FormatException();
    const allowed = {
      'id',
      'name',
      'enabled',
      'position',
      'role',
      'content',
      'extra',
    };
    const required = {'id', 'name', 'enabled', 'role'};
    if (!required.every(value.containsKey) ||
        !value.keys.every(allowed.contains)) {
      throw const FormatException();
    }
    final id = value['id'], name = value['name'], enabled = value['enabled'];
    final role = value['role'];
    if (id is! String ||
        name is! String ||
        enabled is! bool ||
        role is! String ||
        !{'system', 'user', 'assistant'}.contains(role)) {
      throw const FormatException();
    }
    final position = value['position'];
    int? depth;
    var order = PresetPrompt.defaultOrder;
    if (position != null) {
      if (position is! Map<String, Object?> || position['type'] is! String) {
        throw const FormatException();
      }
      switch (position['type']) {
        case 'relative':
          if (position.length != 1) throw const FormatException();
        case 'in_chat':
          if (position['depth'] is! int ||
              position['order'] is! int ||
              position.length != 3) {
            throw const FormatException();
          }
          depth = position['depth'] as int;
          order = position['order'] as int;
        default:
          throw const FormatException();
      }
    }
    final content = value['content'] ?? '';
    if (content is! String) throw const FormatException();
    final extra = value['extra'];
    var cardOverride = true;
    if (extra != null) {
      if (extra is! Map<String, Object?> ||
          extra.keys.any((key) => key != 'forbid_overrides') ||
          (extra['forbid_overrides'] is! bool && extra.isNotEmpty)) {
        throw const FormatException();
      }
      cardOverride = !(extra['forbid_overrides'] as bool? ?? false);
    }
    return PresetPrompt(
      id: id,
      name: name,
      slot: stPresetSlots[id],
      role: switch (role) {
        'system' => PromptRole.system,
        'user' => PromptRole.user,
        _ => PromptRole.assistant,
      },
      content: content,
      enabled: enabled,
      depth: depth,
      order: order,
      cardOverride: cardOverride,
    );
  }

  static String? _string(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! String) throw const FormatException();
    return value;
  }

  static double? _number(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num || !value.isFinite) throw const FormatException();
    return value.toDouble();
  }

  static int? _integer(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! int) throw const FormatException();
    return value;
  }

  static List<String>? _stops(
    Map<String, Object?> map,
    List<String>? fallback,
  ) {
    final value = map['stopping_strings'] ?? map['stop'];
    if (value == null) return fallback;
    if (value is! List || value.any((item) => item is! String)) {
      throw const FormatException();
    }
    return [for (final item in value) item as String];
  }

  static Map<String, String?> _presetIdentifiers(Preset value) {
    final source = value.stSource;
    return source == null
        ? const {}
        : source.promptIdentifiers ??
              StPresetDocument.baseline(source).identifiers;
  }

  static Map<String, Object?> preset(Preset value, {String? ownerId}) {
    final source = value.stSource;
    final identifiers = _presetIdentifiers(value);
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
      if (sampling.topK != null) 'top_k': sampling.topK,
      if (sampling.minP != null) 'min_p': sampling.minP,
      if (sampling.repetitionPenalty != null)
        'repetition_penalty': sampling.repetitionPenalty,
      if (sampling.seed != null) 'seed': sampling.seed,
      if (sampling.stop != null) 'stopping_strings': sampling.stop,
      'squash_system_messages': value.squashSystemMessages,
    };
    return {
      'id': value.id,
      'name': value.name,
      'settings': {
        ...settings,
        if (value.contextTokens != null) 'max_context': value.contextTokens,
        if (value.newChatPrompt.isNotEmpty)
          'new_chat_prompt': value.newChatPrompt,
        if (value.newExampleChatPrompt.isNotEmpty)
          'new_example_chat_prompt': value.newExampleChatPrompt,
      },
      'prompts': [
        for (final prompt in presetRequestPrompts(value, ownerId: ownerId))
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
    if (!prompt.cardOverride) 'extra': {'forbid_overrides': true},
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
