// 将 ST 预设投影到指定生成方式，兼容旧归档绑定并诊断未支持的语义。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/services/preset_rules.dart';
import 'import_json.dart';
import 'st_preset_fields.dart';

/// The order list every character shares, then the one older files used.
const _sharedOrderIds = ['100001', '100000'];
const _inChat = 1;
const _defaultNewChat = '[Start a new Chat]';
const _defaultNewExampleChat = '[Example Chat]';

/// Editor projections keep every supported trigger; a request projects only
/// its mode. The legacy recipe is only used to recover saved archival IDs.
StPresetProjection projectStPreset(
  Map<String, dynamic> root, {
  required String name,
  required String Function() presetId,
  String Function() newId = newOpaqueId,
  List<String>? promptIds,
  String? characterId,
  PromptGenerationMode? generationMode,
  StPresetBindingVersion bindingVersion = StPresetBindingVersion.generationModes,
}) {
  final reader = _StPrompts(
    root,
    newId,
    characterId,
    generationMode,
    bindingVersion,
  );
  var prompts = reader.read();
  if (root.keys.any((key) => !stPresetDocumentFields.contains(key))) {
    reader.unsupported.add(const StPresetUnsupported('unknown_document_field'));
  }
  _diagnoseSettings(root, reader.unsupported);
  if (prompts.length > ResourceCatalogLimits.prompts) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  if (promptIds != null) {
    if (promptIds.length != prompts.length) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    prompts = [
      for (var index = 0; index < prompts.length; index++)
        prompts[index].copyWith(id: promptIds[index]),
    ];
  }
  final preset = Preset(
    id: presetId(),
    name: importLabel(name, '导入的预设'),
    prompts: prompts,
    sampling: _sampling(root),
    contextTokens: switch (root['openai_max_context']) {
      final int value when value >= 1 &&
          value <= ResourceCatalogLimits.contextTokens => value,
      _ => null,
    },
    newChatPrompt: _heading(root['new_chat_prompt'], _defaultNewChat),
    newExampleChatPrompt: _heading(
      root['new_example_chat_prompt'],
      _defaultNewExampleChat,
    ),
    squashSystemMessages: root['squash_system_messages'] == true,
  );
  switch (checkPreset(preset)) {
    case PresetProblem.tooLarge:
      throw const ResourceImportException(ResourceImportIssue.tooLarge);
    case PresetProblem.invalid:
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    case null:
      return StPresetProjection(
        preset: preset,
        identifiers: {
          for (var i = 0; i < prompts.length; i++)
            prompts[i].id: reader.identifiers[i],
        },
        orderIndex: reader.orderIndex,
        unsupported: List.unmodifiable(reader.unsupported),
      );
  }
}

final class StPresetProjection {
  const StPresetProjection({
    required this.preset,
    required this.identifiers,
    required this.orderIndex,
    required this.unsupported,
  });

  final Preset preset;
  final Map<String, String?> identifiers;
  final int? orderIndex;
  final List<StPresetUnsupported> unsupported;
}

final class _StPrompts {
  _StPrompts(
    this.root,
    this.newId,
    this.characterId,
    this.generationMode,
    this.bindingVersion,
  );

  final String? characterId;
  final PromptGenerationMode? generationMode;
  final StPresetBindingVersion bindingVersion;
  final identifiers = <String?>[];
  final unsupported = <StPresetUnsupported>[];
  int? orderIndex;
  final Map<String, dynamic> root;
  final String Function() newId;
  final _ids = <String>{};
  final _reserved = <String>{};
  final _ambiguous = <String>{};
  final _slotsUsed = <PresetSlot>{};

  List<PresetPrompt> read() {
    _inspectOrders();
    final definitions = <String, Map<String, dynamic>>{};
    final values = root['prompts'] as List;
    for (var index = 0; index < values.length; index++) {
      final value = values[index];
      if (value is Map<String, dynamic> && value['identifier'] is String) {
        if (value.keys.any((key) => !stPresetPromptFields.contains(key))) {
          unsupported.add(StPresetUnsupported(
            'unknown_prompt_field',
            promptIndex: index,
          ));
        }
        final identifier = value['identifier'] as String;
        if (definitions.containsKey(identifier)) {
          _ambiguous.add(identifier);
          unsupported.add(const StPresetUnsupported('duplicate_identifier'));
        } else {
          definitions[identifier] = value;
        }
        _reserved.add(identifier);
      } else {
        unsupported.add(const StPresetUnsupported('prompt_definition'));
      }
    }
    final result = <PresetPrompt>[];
    final placed = <String>{};
    for (final item in _order()) {
      if (item is! Map<String, dynamic>) {
        unsupported.add(const StPresetUnsupported('prompt_order_entry'));
        continue;
      }
      final identifier = item['identifier'];
      if (identifier is! String || !placed.add(identifier)) {
        unsupported.add(const StPresetUnsupported('prompt_order_entry'));
        continue;
      }
      final prompt = _prompt(
        identifier,
        definitions[identifier],
        enabled: item['enabled'] != false,
      );
      if (prompt != null) {
        result.add(prompt);
        identifiers.add(identifier);
      }
    }
    // Prompts the order never mentions are kept, but not sent.
    for (final MapEntry(key: identifier, value: definition)
        in definitions.entries) {
      if (placed.contains(identifier)) {
        continue;
      }
      final prompt = _prompt(identifier, definition, enabled: false);
      if (prompt != null) {
        result.add(prompt);
        identifiers.add(identifier);
      }
    }
    return _withHistory(result);
  }

  /// Exact owner first, then shared defaults. Never another owner's list.
  List<dynamic> _order() {
    final orders = root['prompt_order'];
    if (orders is! List || orders.isEmpty) {
      unsupported.add(const StPresetUnsupported('prompt_order_missing'));
      return const [];
    }
    for (final owner in [?characterId, ..._sharedOrderIds]) {
      for (var index = 0; index < orders.length; index++) {
        final value = orders[index] as Map<String, dynamic>;
        if ('${value['character_id']}' == owner) {
          orderIndex = index;
          return value['order'] as List;
        }
      }
    }
    unsupported.add(const StPresetUnsupported('prompt_order_unmatched'));
    return const [];
  }

  void _inspectOrders() {
    final orders = (root['prompt_order'] as List?) ?? const [];
    for (var index = 0; index < orders.length; index++) {
      final owner = orders[index] as Map<String, dynamic>;
      if (owner.keys.any((key) => key != 'character_id' && key != 'order')) {
        unsupported.add(StPresetUnsupported(
          'unknown_order_owner_field',
          orderIndex: index,
        ));
      }
      for (final entry in (owner['order'] as List).cast<Map<String, dynamic>>()) {
        if (entry.keys.any((key) => key != 'identifier' && key != 'enabled')) {
          unsupported.add(StPresetUnsupported(
            'unknown_order_entry_field',
            orderIndex: index,
          ));
        }
      }
    }
  }

  PresetPrompt? _prompt(
    String identifier,
    Map<String, dynamic>? definition, {
    required bool enabled,
  }) {
    final slot = stPresetSlots[identifier];
    // An unknown marker has nothing to send; neither has an undefined text.
    if (slot == null && (definition == null || definition['marker'] == true)) {
      unsupported.add(StPresetUnsupported(
        definition == null ? 'undefined_identifier' : 'unknown_marker',
      ));
      return null;
    }
    if (slot != null && !_slotsUsed.add(slot)) {
      unsupported.add(const StPresetUnsupported('duplicate_builtin_slot'));
      return null;
    }
    final content = definition?['content'];
    final text = content is String && (slot?.hasContent ?? true)
        ? content.replaceAll('\u0000', '')
        : '';
    if (text.length > ResourceCatalogLimits.promptContent) {
      throw const ResourceImportException(ResourceImportIssue.tooLarge);
    }
    final position = definition?['injection_position'];
    final trigger = definition?['injection_trigger'];
    var supported = !_ambiguous.contains(identifier);
    if (slot == null && definition?['system_prompt'] == true) {
      unsupported.add(const StPresetUnsupported('unknown_system_prompt'));
      supported = false;
    }
    if (content is String && content.contains('\u0000')) {
      unsupported.add(const StPresetUnsupported('content'));
    }
    final rawName = definition?['name'];
    final name = importLabel(rawName, identifier);
    if (rawName != null && rawName != name) {
      unsupported.add(const StPresetUnsupported('name'));
    }
    var triggers = const PresetGenerationTriggers.unrestricted();
    if (bindingVersion == StPresetBindingVersion.normalOnly) {
      // Old bindings are positional: do not reintroduce rows when reading
      // their baseline, or treat its historically omitted trigger as an edit.
      final unknownTrigger =
          trigger is List && trigger.any((value) => value != 'normal');
      if (unknownTrigger || (trigger != null && trigger is! List)) {
        unsupported.add(const StPresetUnsupported('injection_trigger'));
        supported = supported && trigger is List && trigger.contains('normal');
      }
    } else {
      final projected = _readTriggers(trigger);
      if (projected == null) {
        supported = false;
      } else if (slot == PresetSlot.history) {
        // The required history falls back to an unrestricted Nyx slot.
        supported = supported && projected.isUnrestricted;
      } else {
        triggers = projected;
        final mode = generationMode;
        if (mode != null && !triggers.matches(mode)) supported = false;
      }
    }
    if (position != null && position != 0 && position != _inChat) {
      unsupported.add(const StPresetUnsupported('injection_position'));
      supported = false;
    }
    if (position == _inChat && !(slot?.allowsDepth ?? true)) {
      unsupported.add(const StPresetUnsupported('injection_position'));
      supported = false;
    }
    for (final field in ['injection_depth', 'injection_order']) {
      final value = definition?[field];
      final max = field == 'injection_depth'
          ? PresetPrompt.maxDepth
          : PresetPrompt.maxOrder;
      if (value != null && (value is! int || value < 0 || value > max)) {
        unsupported.add(StPresetUnsupported(field));
        supported = false;
      }
    }
    for (final field in ['forbid_overrides', 'marker', 'system_prompt']) {
      final value = definition?[field];
      if (value != null && value is! bool) {
        unsupported.add(StPresetUnsupported(field));
        supported = false;
      }
    }
    final role = definition?['role'];
    if (role != null && !['system', 'user', 'assistant'].contains(role)) {
      unsupported.add(const StPresetUnsupported('role'));
      supported = false;
    }
    if (content != null && content is! String) {
      unsupported.add(const StPresetUnsupported('content'));
      supported = false;
    }
    if (slot != null &&
        !slot.hasContent &&
        content is String &&
        content.isNotEmpty) {
      unsupported.add(const StPresetUnsupported('builtin_content'));
      supported = false;
    }
    if (slot?.hasContent == true && definition?['marker'] == true) {
      unsupported.add(const StPresetUnsupported('marker'));
      supported = false;
    }
    // Unsafe definitions stay solely in the archive. They cannot be enabled
    // later through a normal Nyx prompt edit and accidentally gain semantics.
    if (!supported && slot != PresetSlot.history) {
      return null;
    }
    return PresetPrompt(
      id: ResourceCatalogLimits.validId(identifier) && _ids.add(identifier)
          ? identifier
          : _freshId(),
      name: name,
      slot: slot,
      role: switch (definition?['role']) {
        'user' => PromptRole.user,
        'assistant' => PromptRole.assistant,
        _ => PromptRole.system,
      },
      content: text,
      enabled: supported && enabled,
      depth: position == _inChat && (slot?.allowsDepth ?? true)
          ? importBounded(
              definition?['injection_depth'],
              PresetPrompt.defaultDepth,
              PresetPrompt.maxDepth,
            )
          : null,
      order: importBounded(
        definition?['injection_order'],
        PresetPrompt.defaultOrder,
        PresetPrompt.maxOrder,
      ),
      cardOverride: definition?['forbid_overrides'] != true,
      generationTriggers: triggers,
    );
  }

  PresetGenerationTriggers? _readTriggers(Object? raw) {
    if (raw == null || (raw is List && raw.isEmpty)) {
      return const PresetGenerationTriggers.unrestricted();
    }
    final modes = <PromptGenerationMode>{};
    var hasUnknown = raw is! List;
    if (raw is List) {
      for (final value in raw) {
        final mode = stPresetGenerationModes[value];
        if (mode == null) {
          hasUnknown = true;
        } else {
          modes.add(mode);
        }
      }
    }
    if (hasUnknown) {
      unsupported.add(const StPresetUnsupported('injection_trigger'));
    }
    // A nonempty external restriction with no match is not a wildcard.
    return modes.isEmpty ? null : PresetGenerationTriggers.only(modes);
  }

  /// A request without the conversation is useless, so the history is always
  /// present and switched on.
  List<PresetPrompt> _withHistory(List<PresetPrompt> prompts) {
    final index = prompts.indexWhere((p) => p.slot == PresetSlot.history);
    if (index >= 0) {
      if (!prompts[index].enabled) {
        unsupported.add(const StPresetUnsupported('required_history'));
        prompts[index] = PresetPrompt(
          id: prompts[index].id,
          name: prompts[index].name,
          slot: PresetSlot.history,
        );
      }
      return prompts;
    }
    unsupported.add(const StPresetUnsupported('required_history'));
    final history = _prompt('chatHistory', null, enabled: true)!;
    final closing = prompts.indexWhere((p) => p.slot == PresetSlot.postHistory);
    final at = closing < 0 ? prompts.length : closing;
    identifiers.insert(at, null);
    prompts.insert(at, history);
    return prompts;
  }

  String _freshId() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = newId();
      if (ResourceCatalogLimits.validId(id) &&
          !_reserved.contains(id) &&
          _ids.add(id)) {
        return id;
      }
    }
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
}

void _diagnoseSettings(
  Map<String, dynamic> root,
  List<StPresetUnsupported> unsupported,
) {
  for (final entry in <String, (num, num)>{
    'temperature': (0, SamplingParameters.maxTemperature),
    'top_p': (0, 1),
    'frequency_penalty': (
      -SamplingParameters.maxPenalty, SamplingParameters.maxPenalty,
    ),
    'presence_penalty': (
      -SamplingParameters.maxPenalty, SamplingParameters.maxPenalty,
    ),
  }.entries) {
    final value = root[entry.key];
    if (root.containsKey(entry.key) &&
        (value is! num || value < entry.value.$1 || value > entry.value.$2)) {
      unsupported.add(StPresetUnsupported(entry.key));
    }
  }
  final contextTokens = root['openai_max_context'];
  if (root.containsKey('openai_max_context') &&
      (contextTokens is! int ||
          contextTokens < 1 ||
          contextTokens > ResourceCatalogLimits.contextTokens)) {
    unsupported.add(const StPresetUnsupported('openai_max_context'));
  }
  for (final entry in <String, (num, num)>{
    'min_p': (0, 1),
    'repetition_penalty': (0, SamplingParameters.maxRepetitionPenalty),
  }.entries) {
    final value = root[entry.key];
    if (root.containsKey(entry.key) &&
        (value is! num || value < entry.value.$1 || value > entry.value.$2)) {
      unsupported.add(StPresetUnsupported(entry.key));
    }
  }
  final topK = root['top_k'];
  if (root.containsKey('top_k') &&
      (topK is! int || topK < 0 || topK > SamplingParameters.maxTopK)) {
    unsupported.add(const StPresetUnsupported('top_k'));
  }
  // ST 用 -1 表示随机种子，按未设置处理。
  final seed = root['seed'];
  if (root.containsKey('seed') &&
      (seed is! int || seed < -1 || seed > SamplingParameters.maxSeed)) {
    unsupported.add(const StPresetUnsupported('seed'));
  }
  for (final key in stPresetStopFields) {
    final value = root[key];
    if (root.containsKey(key) &&
        (value is! List ||
            !value.every((item) => item is String) ||
            !SamplingParameters.validStop(
              [for (final item in value.cast<String>()) if (item.isNotEmpty) item],
            ))) {
      unsupported.add(StPresetUnsupported(key));
    }
  }
  final tokens = root['openai_max_tokens'];
  if (root.containsKey('openai_max_tokens') &&
      (tokens is! int || tokens < 1 || tokens > SamplingParameters.maxTokensLimit)) {
    unsupported.add(const StPresetUnsupported('openai_max_tokens'));
  }
  for (final key in ['new_chat_prompt', 'new_example_chat_prompt']) {
    final value = root[key];
    if (root.containsKey(key) &&
        (value is! String ||
            value.contains('\u0000') ||
            value.length > ResourceCatalogLimits.presetHeading)) {
      unsupported.add(StPresetUnsupported(key));
    }
  }
  if (root.containsKey('squash_system_messages') &&
      root['squash_system_messages'] is! bool) {
    unsupported.add(const StPresetUnsupported('squash_system_messages'));
  }
}

SamplingParameters _sampling(Map<String, dynamic> root) {
  double? number(String key, double min, double max) {
    final value = root[key];
    if (value is! num || !value.isFinite) {
      return null;
    }
    return value.toDouble().clamp(min, max).toDouble();
  }

  // A penalty of zero is what providers assume anyway.
  double? penalty(String key) {
    final value = number(
      key,
      -SamplingParameters.maxPenalty,
      SamplingParameters.maxPenalty,
    );
    return value == 0 ? null : value;
  }

  final maxTokens = root['openai_max_tokens'];
  final topK = root['top_k'];
  final seed = root['seed'];
  // ST 默认值 top_k 0、min_p 0、repetition_penalty 1 均为关闭，不发送。
  final minP = number('min_p', 0, 1);
  final repetition = number(
    'repetition_penalty',
    0,
    SamplingParameters.maxRepetitionPenalty,
  );
  return SamplingParameters(
    topK: topK is num && topK.isFinite && topK >= 1
        ? topK.round().clamp(1, SamplingParameters.maxTopK)
        : null,
    minP: minP == 0 ? null : minP,
    repetitionPenalty: repetition == 0 || repetition == 1 ? null : repetition,
    stop: _stop(root),
    seed: seed is int && seed >= 0 && seed <= SamplingParameters.maxSeed
        ? seed
        : null,
    temperature: number('temperature', 0, SamplingParameters.maxTemperature),
    topP: number('top_p', 0, 1),
    frequencyPenalty: penalty('frequency_penalty'),
    presencePenalty: penalty('presence_penalty'),
    maxTokens: maxTokens is num && maxTokens.isFinite && maxTokens >= 1
        ? maxTokens.round().clamp(1, SamplingParameters.maxTokensLimit)
        : null,
  );
}

/// 取第一个存在的停止序列键；丢弃空项与非字符串，超出上限的部分截断。
List<String>? _stop(Map<String, dynamic> root) {
  for (final key in stPresetStopFields) {
    final value = root[key];
    if (value is! List) continue;
    final items = [
      for (final item in value)
        if (item is String && item.isNotEmpty)
          item.length > SamplingParameters.maxStopLength
              ? item.substring(0, SamplingParameters.maxStopLength)
              : item,
    ].take(SamplingParameters.maxStopSequences).toList();
    return items.isEmpty ? null : items;
  }
  return null;
}

String _heading(Object? value, String fallback) {
  final text = value is String ? value.replaceAll('\u0000', '') : fallback;
  return text.length > ResourceCatalogLimits.presetHeading
      ? text.substring(0, ResourceCatalogLimits.presetHeading)
      : text;
}
