// 严格映射 v11 预设原文、上下文预算与投影，并只读兼容旧版条目。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/preset_rules.dart';
import 'catalog_json.dart';
import 'st_preset_document.dart';

abstract final class PresetMapper {
  static const _legacyPromptId = 'legacy-system-prompt';
  static const _keys = {
    'id', 'name', 'revision', 'prompts', 'sampling', 'newChatPrompt',
    'newExampleChatPrompt', 'squashSystemMessages',
  };

  static Map<String, Object?> encode(Preset preset) {
    validateSource(preset.stSource);
    return {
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
      'contextTokens': preset.contextTokens,
      'newChatPrompt': preset.newChatPrompt,
      'newExampleChatPrompt': preset.newExampleChatPrompt,
      'squashSystemMessages': preset.squashSystemMessages,
      'stSource': preset.stSource == null ? null : {
        'document': preset.stSource!.document,
        'promptIds': preset.stSource!.promptIds,
        'characterId': preset.stSource!.characterId,
      },
    };
  }

  static Preset decode(Object? value) =>
      _decode(value, hasSource: true, hasContextTokens: true);

  /// Catalog versions 3 through 8 have exactly the old projection keys.
  static Preset decodeV7(Object? value) =>
      _decode(value, hasSource: false, hasContextTokens: false);

  /// Catalog versions 9 and 10 have source archives but no context budget.
  static Preset decodeV10(Object? value) =>
      _decode(value, hasSource: true, hasContextTokens: false);

  static Preset _decode(
    Object? value, {
    required bool hasSource,
    required bool hasContextTokens,
  }) {
    final map = jsonObject(value, {
      ..._keys,
      if (hasContextTokens) 'contextTokens',
      if (hasSource) 'stSource',
    });
    final sampling = jsonObject(map['sampling'], const {
      'temperature',
      'topP',
      'frequencyPenalty',
      'presencePenalty',
      'maxTokens',
    });
    return Preset(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      contextTokens: hasContextTokens
          ? jsonOptional<int>(map, 'contextTokens')
          : null,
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
        maxTokens: jsonOptional<int>(sampling, 'maxTokens'),
      ),
      newChatPrompt: jsonString(map, 'newChatPrompt'),
      newExampleChatPrompt: jsonString(map, 'newExampleChatPrompt'),
      squashSystemMessages: jsonBool(map, 'squashSystemMessages'),
      stSource: hasSource ? _source(map['stSource']) : null,
    );
  }

  static StPresetSource? _source(Object? value) {
    if (value == null) {
      return null;
    }
    final map = jsonObject(value, const {'document', 'promptIds', 'characterId'});
    final source = StPresetSource(
      document: jsonString(map, 'document'),
      promptIds: jsonList(map, 'promptIds', max: ResourceCatalogLimits.prompts)
          .map((value) {
            if (value is! String) {
              throw const FormatException();
            }
            return value;
          }).toList(),
      characterId: jsonOptional<String>(map, 'characterId'),
    );
    validateSource(source);
    return source;
  }

  static void validateSource(StPresetSource? source) {
    if (source == null) {
      return;
    }
    if (source.promptIds.length > ResourceCatalogLimits.prompts ||
        source.document.length > StPresetSource.maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    if (source.promptIds.toSet().length != source.promptIds.length ||
        source.promptIds.any((id) => !ResourceCatalogLimits.validId(id)) ||
        (source.characterId != null &&
            (source.characterId!.isEmpty ||
                source.characterId!.length > StPresetSource.maxCharacterId))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    try {
      StPresetDocument.baseline(source);
    } on ResourceImportException catch (error) {
      throw ResourceCatalogException(
        error.issue == ResourceImportIssue.tooLarge
            ? ResourceCatalogIssue.tooLarge
            : ResourceCatalogIssue.invalid,
      );
    }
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
    return PresetPrompt(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      slot: map['slot'] == null
          ? null
          : jsonEnum(PresetSlot.values, map, 'slot'),
      role: jsonEnum(PromptRole.values, map, 'role'),
      content: jsonString(map, 'content'),
      enabled: jsonBool(map, 'enabled'),
      depth: jsonOptional<int>(map, 'depth'),
      order: jsonInt(map, 'order'),
      cardOverride: jsonBool(map, 'cardOverride'),
    );
  }

  static double? _number(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value == null) {
      return null;
    }
    if (value is! num) {
      throw const FormatException();
    }
    return value.toDouble();
  }
}
