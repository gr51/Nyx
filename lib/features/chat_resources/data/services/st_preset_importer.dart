// 把 SillyTavern 的对话补全预设 JSON 转成本应用的预设：条目、顺序、开关与采样参数。
import 'dart:convert';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_import.dart';
import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/preset_rules.dart';

const _slots = <String, PresetSlot>{
  'main': PresetSlot.main,
  'worldInfoBefore': PresetSlot.loreBefore,
  'personaDescription': PresetSlot.persona,
  'charDescription': PresetSlot.description,
  'charPersonality': PresetSlot.personality,
  'scenario': PresetSlot.scenario,
  'worldInfoAfter': PresetSlot.loreAfter,
  'dialogueExamples': PresetSlot.examples,
  'chatHistory': PresetSlot.history,
  'jailbreak': PresetSlot.postHistory,
};

/// The order list every character shares, then the one older files used.
const _sharedOrderIds = ['100001', '100000'];
const _inChat = 1;
const _defaultNewChat = '[Start a new Chat]';
const _defaultNewExampleChat = '[Example Chat]';
final _controls = RegExp(r'[\x00-\x1f\x7f]');

/// Reads a preset exported by SillyTavern or a compatible app.
///
/// Prompts keep the order and switches of the file's shared order list;
/// prompts outside that list follow, switched off. What this app does not
/// send — connection settings, token budgets, group and continue prompts — is
/// left out. The result is an unsaved draft named [name].
Preset importStPreset(
  List<int> bytes, {
  required String name,
  String Function() newId = newOpaqueId,
}) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const PresetImportException(PresetImportIssue.unreadable);
  }
  if (root is! Map<String, dynamic> || root['prompts'] is! List) {
    throw const PresetImportException(PresetImportIssue.notPreset);
  }
  final prompts = _StPrompts(root, newId).read();
  if (prompts.length > ResourceCatalogLimits.prompts) {
    throw const PresetImportException(PresetImportIssue.tooLarge);
  }
  final preset = Preset(
    id: newId(),
    name: _label(name, '导入的预设'),
    prompts: prompts,
    sampling: _sampling(root),
    newChatPrompt: _heading(root['new_chat_prompt'], _defaultNewChat),
    newExampleChatPrompt: _heading(
      root['new_example_chat_prompt'],
      _defaultNewExampleChat,
    ),
    squashSystemMessages: root['squash_system_messages'] == true,
  );
  switch (checkPreset(preset)) {
    case PresetProblem.tooLarge:
      throw const PresetImportException(PresetImportIssue.tooLarge);
    case PresetProblem.invalid:
      throw const PresetImportException(PresetImportIssue.notPreset);
    case null:
      return preset;
  }
}

final class _StPrompts {
  _StPrompts(this.root, this.newId);

  final Map<String, dynamic> root;
  final String Function() newId;
  final _ids = <String>{};
  final _slotsUsed = <PresetSlot>{};

  List<PresetPrompt> read() {
    final definitions = <String, Map<String, dynamic>>{};
    for (final value in root['prompts'] as List) {
      if (value is Map<String, dynamic> && value['identifier'] is String) {
        definitions.putIfAbsent(value['identifier'] as String, () => value);
      }
    }
    final result = <PresetPrompt>[];
    final placed = <String>{};
    for (final item in _order()) {
      if (item is! Map<String, dynamic>) continue;
      final identifier = item['identifier'];
      if (identifier is! String || !placed.add(identifier)) continue;
      final prompt = _prompt(
        identifier,
        definitions[identifier],
        enabled: item['enabled'] != false,
      );
      if (prompt != null) result.add(prompt);
    }
    // Prompts the order never mentions are kept, but not sent.
    for (final MapEntry(key: identifier, value: definition)
        in definitions.entries) {
      if (placed.contains(identifier)) continue;
      final prompt = _prompt(identifier, definition, enabled: false);
      if (prompt != null) result.add(prompt);
    }
    return _withHistory(result);
  }

  /// The shared order list, else whichever list comes first, else none.
  List<dynamic> _order() {
    final orders = root['prompt_order'];
    if (orders is! List) return const [];
    List<dynamic>? first;
    final byOwner = <String, List<dynamic>>{};
    for (final value in orders) {
      if (value is! Map<String, dynamic> || value['order'] is! List) continue;
      final order = value['order'] as List;
      first ??= order;
      byOwner.putIfAbsent('${value['character_id']}', () => order);
    }
    for (final id in _sharedOrderIds) {
      if (byOwner[id] case final order?) return order;
    }
    return first ?? const [];
  }

  PresetPrompt? _prompt(
    String identifier,
    Map<String, dynamic>? definition, {
    required bool enabled,
  }) {
    final slot = _slots[identifier];
    // An unknown marker has nothing to send; neither has an undefined text.
    if (slot == null && (definition == null || definition['marker'] == true)) {
      return null;
    }
    if (slot != null && !_slotsUsed.add(slot)) return null;
    final content = definition?['content'];
    final text = content is String && (slot?.hasContent ?? true)
        ? content.replaceAll('\u0000', '')
        : '';
    if (text.length > ResourceCatalogLimits.promptContent) {
      throw const PresetImportException(PresetImportIssue.tooLarge);
    }
    final position = definition?['injection_position'];
    final trigger = definition?['injection_trigger'];
    return PresetPrompt(
      id: ResourceCatalogLimits.validId(identifier) && _ids.add(identifier)
          ? identifier
          : _freshId(),
      name: _label(definition?['name'], identifier),
      slot: slot,
      role: switch (definition?['role']) {
        'user' => PromptRole.user,
        'assistant' => PromptRole.assistant,
        _ => PromptRole.system,
      },
      content: text,
      // A prompt reserved for other kinds of generation never fires here.
      enabled:
          (enabled || slot == PresetSlot.history) &&
          (trigger is! List || trigger.isEmpty || trigger.contains('normal')),
      depth: position == _inChat && (slot?.allowsDepth ?? true)
          ? _bounded(
              definition?['injection_depth'],
              PresetPrompt.defaultDepth,
              PresetPrompt.maxDepth,
            )
          : null,
      order: _bounded(
        definition?['injection_order'],
        PresetPrompt.defaultOrder,
        PresetPrompt.maxOrder,
      ),
      cardOverride: definition?['forbid_overrides'] != true,
    );
  }

  /// A request without the conversation is useless, so the history is always
  /// present and switched on.
  List<PresetPrompt> _withHistory(List<PresetPrompt> prompts) {
    final index = prompts.indexWhere((p) => p.slot == PresetSlot.history);
    if (index >= 0) {
      prompts[index] = prompts[index].copyWith(enabled: true);
      return prompts;
    }
    final history = _prompt('chatHistory', null, enabled: true)!;
    final closing = prompts.indexWhere((p) => p.slot == PresetSlot.postHistory);
    prompts.insert(closing < 0 ? prompts.length : closing, history);
    return prompts;
  }

  String _freshId() {
    while (true) {
      final id = newId();
      if (_ids.add(id)) return id;
    }
  }
}

SamplingParameters _sampling(Map<String, dynamic> root) {
  double? number(String key, double min, double max) {
    final value = root[key];
    if (value is! num || !value.isFinite) return null;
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
  return SamplingParameters(
    temperature: number('temperature', 0, SamplingParameters.maxTemperature),
    topP: number('top_p', 0, 1),
    frequencyPenalty: penalty('frequency_penalty'),
    presencePenalty: penalty('presence_penalty'),
    maxTokens: maxTokens is num && maxTokens.isFinite && maxTokens >= 1
        ? maxTokens.round().clamp(1, SamplingParameters.maxTokensLimit)
        : null,
  );
}

int _bounded(Object? value, int fallback, int max) =>
    value is num && value.isFinite ? value.round().clamp(0, max) : fallback;

String _heading(Object? value, String fallback) {
  final text = value is String ? value.replaceAll('\u0000', '') : fallback;
  return text.length > ResourceCatalogLimits.presetHeading
      ? text.substring(0, ResourceCatalogLimits.presetHeading)
      : text;
}

/// A single-line label no longer than a resource name.
String _label(Object? value, String fallback) {
  var text = value is String ? value.replaceAll(_controls, ' ').trim() : '';
  if (text.isEmpty) text = fallback.replaceAll(_controls, ' ').trim();
  if (text.length > ResourceCatalogLimits.name) {
    text = text.substring(0, ResourceCatalogLimits.name).trim();
  }
  return text.isEmpty ? '未命名' : text;
}
