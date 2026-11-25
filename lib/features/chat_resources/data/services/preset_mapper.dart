// 在目录 JSON 与预设之间转换，并把旧版只有一段系统指令的预设升级为条目。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/preset_rules.dart';
import 'catalog_json.dart';

abstract final class PresetMapper {
  static const _legacyPromptId = 'legacy-system-prompt';

  static Map<String, Object?> encode(Preset preset) => {
    'id': preset.id,
    'name': preset.name,
    'revision': preset.revision,
    'prompts': [
      for (final prompt in preset.prompts)
        {
          'id': prompt.id,
          'name': prompt.name,
          'slot': prompt.slot?.name,
          'role': prompt.role.name,
          'content': prompt.content,
          'enabled': prompt.enabled,
          'depth': prompt.depth,
          'order': prompt.order,
          'cardOverride': prompt.cardOverride,
        },
    ],
    'sampling': {
      'temperature': preset.sampling.temperature,
      'topP': preset.sampling.topP,
      'frequencyPenalty': preset.sampling.frequencyPenalty,
      'presencePenalty': preset.sampling.presencePenalty,
      'maxTokens': preset.sampling.maxTokens,
    },
    'newChatPrompt': preset.newChatPrompt,
    'newExampleChatPrompt': preset.newExampleChatPrompt,
    'squashSystemMessages': preset.squashSystemMessages,
  };

  static Preset decode(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'name',
      'revision',
      'prompts',
      'sampling',
      'newChatPrompt',
      'newExampleChatPrompt',
      'squashSystemMessages',
    });
    final sampling = jsonObject(map['sampling'], const {
      'temperature',
      'topP',
      'frequencyPenalty',
      'presencePenalty',
      'maxTokens',
    });
    final maxTokens = sampling['maxTokens'];
    if (maxTokens != null && maxTokens is! int) throw const FormatException();
    return Preset(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      prompts: jsonList(
        map,
        'prompts',
        max: ResourceCatalogLimits.prompts,
      ).map(_prompt).toList(),
      sampling: SamplingParameters(
        temperature: _number(sampling, 'temperature'),
        topP: _number(sampling, 'topP'),
        frequencyPenalty: _number(sampling, 'frequencyPenalty'),
        presencePenalty: _number(sampling, 'presencePenalty'),
        maxTokens: maxTokens as int?,
      ),
      newChatPrompt: jsonString(map, 'newChatPrompt'),
      newExampleChatPrompt: jsonString(map, 'newExampleChatPrompt'),
      squashSystemMessages: jsonBool(map, 'squashSystemMessages'),
    );
  }

  /// Reads a preset stored before prompts existed. Its single instruction is
  /// kept as a prompt of its own right after the standard main prompt.
  static Preset decodeLegacy(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'name',
      'revision',
      'systemPrompt',
    });
    final standard = standardPresetPrompts();
    final draft = newPresetDraft(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
    );
    return draft.copyWith(
      revision: jsonInt(map, 'revision'),
      prompts: [
        standard.first,
        PresetPrompt(
          id: _legacyPromptId,
          name: '系统指令',
          content: jsonString(map, 'systemPrompt'),
        ),
        ...standard.skip(1),
      ],
    );
  }

  static PresetPrompt _prompt(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'name',
      'slot',
      'role',
      'content',
      'enabled',
      'depth',
      'order',
      'cardOverride',
    });
    final depth = map['depth'];
    if (depth != null && depth is! int) throw const FormatException();
    return PresetPrompt(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      slot: map['slot'] == null
          ? null
          : _named(PresetSlot.values, jsonString(map, 'slot')),
      role: _named(PromptRole.values, jsonString(map, 'role')),
      content: jsonString(map, 'content'),
      enabled: jsonBool(map, 'enabled'),
      depth: depth as int?,
      order: jsonInt(map, 'order'),
      cardOverride: jsonBool(map, 'cardOverride'),
    );
  }

  static T _named<T extends Enum>(List<T> values, String name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    throw const FormatException();
  }

  static double? _number(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value == null) return null;
    if (value is! num) throw const FormatException();
    return value.toDouble();
  }
}
