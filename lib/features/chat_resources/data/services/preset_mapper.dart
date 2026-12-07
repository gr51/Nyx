// 严格映射预设的原文绑定、上下文预算、采样参数与生成触发条件，并兼容旧目录。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/preset_prompt_order.dart';
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/preset_rules.dart';
import 'catalog_json.dart';
import 'st_preset_migration.dart';

abstract final class PresetMapper {
  static const _legacyPromptId = 'legacy-system-prompt';
  static const _keys = {
    'id',
    'name',
    'revision',
    'prompts',
    'sampling',
    'newChatPrompt',
    'newExampleChatPrompt',
    'squashSystemMessages',
  };

  static Map<String, Object?> encode(Preset preset) {
    final source = preset.stSource;
    validateSource(source);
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
            if (!prompt.generationTriggers.isUnrestricted)
              'generationTriggers': [
                for (final mode in PromptGenerationMode.values)
                  if (prompt.generationTriggers.modes.contains(mode)) mode.name,
              ],
          },
      ],
      'promptOrders': [
        for (final order in preset.promptOrders)
          {
            'id': order.id,
            'ownerId': order.ownerId,
            'entries': [
              for (final entry in order.entries)
                {'promptId': entry.promptId, 'enabled': entry.enabled},
            ],
          },
      ],
      'defaultPromptOrderId': preset.defaultPromptOrderId,
      'selectedPromptOrderId': preset.selectedPromptOrderId,
      'sampling': {
        'temperature': preset.sampling.temperature,
        'topP': preset.sampling.topP,
        'frequencyPenalty': preset.sampling.frequencyPenalty,
        'presencePenalty': preset.sampling.presencePenalty,
        'maxTokens': preset.sampling.maxTokens,
      },
      // 后加的采样项单独存放且仅在设置时写出，旧目录的 sampling 结构保持不变。
      'samplingExtra': ?_extraSampling(preset.sampling),
      'contextTokens': preset.contextTokens,
      'newChatPrompt': preset.newChatPrompt,
      'newExampleChatPrompt': preset.newExampleChatPrompt,
      'squashSystemMessages': preset.squashSystemMessages,
      'stSource': source == null
          ? null
          : {
              'document': source.document,
              'promptIds': source.promptIds,
              'characterId': source.characterId,
              if (source.bindingVersion != StPresetBindingVersion.normalOnly)
                'bindingVersion': source.bindingVersion.name,
              if (source.promptIdentifiers != null)
                'promptIdentifiers': source.promptIdentifiers,
            },
    };
  }

  static Preset decode(Object? value) => _decode(
    value,
    hasSource: true,
    hasContextTokens: true,
    allowGenerationFields: true,
  );

  /// Catalog versions 3 through 8 have exactly the old projection keys.
  static Preset decodeV7(Object? value) => _decode(
    value,
    hasSource: false,
    hasContextTokens: false,
    allowGenerationFields: false,
  );

  /// Catalog versions 9 and 10 have source archives but no context budget.
  static Preset decodeV10(Object? value) => _decode(
    value,
    hasSource: true,
    hasContextTokens: false,
    allowGenerationFields: false,
  );

  static Preset _decode(
    Object? value, {
    required bool hasSource,
    required bool hasContextTokens,
    required bool allowGenerationFields,
  }) {
    final hasExtra =
        allowGenerationFields &&
        value is Map<String, dynamic> &&
        value.containsKey('samplingExtra');
    final hasOrders =
        allowGenerationFields &&
        value is Map<String, dynamic> &&
        value.containsKey('promptOrders');
    final map = jsonObject(value, {
      ..._keys,
      if (hasContextTokens) 'contextTokens',
      if (hasSource) 'stSource',
      if (hasExtra) 'samplingExtra',
      if (hasOrders) ...{
        'promptOrders',
        'defaultPromptOrderId',
        'selectedPromptOrderId',
      },
    });
    final sampling = jsonObject(map['sampling'], const {
      'temperature',
      'topP',
      'frequencyPenalty',
      'presencePenalty',
      'maxTokens',
    });
    final extra = hasExtra ? _readExtraSampling(map['samplingExtra']) : null;
    final preset = Preset(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      contextTokens: hasContextTokens
          ? jsonOptional<int>(map, 'contextTokens')
          : null,
      prompts: jsonList(map, 'prompts')
          .map(
            (value) =>
                _prompt(value, allowGenerationFields: allowGenerationFields),
          )
          .toList(),
      promptOrders: hasOrders
          ? jsonList(map, 'promptOrders').map(_order).toList()
          : const [],
      defaultPromptOrderId: hasOrders
          ? jsonOptional<String>(map, 'defaultPromptOrderId')
          : null,
      selectedPromptOrderId: hasOrders
          ? jsonOptional<String>(map, 'selectedPromptOrderId')
          : null,
      sampling: SamplingParameters(
        temperature: _number(sampling, 'temperature'),
        topP: _number(sampling, 'topP'),
        frequencyPenalty: _number(sampling, 'frequencyPenalty'),
        presencePenalty: _number(sampling, 'presencePenalty'),
        maxTokens: jsonOptional<int>(sampling, 'maxTokens'),
        topK: extra?.topK,
        minP: extra?.minP,
        repetitionPenalty: extra?.repetitionPenalty,
        stop: extra?.stop,
        seed: extra?.seed,
      ),
      newChatPrompt: jsonString(map, 'newChatPrompt'),
      newExampleChatPrompt: jsonString(map, 'newExampleChatPrompt'),
      squashSystemMessages: jsonBool(map, 'squashSystemMessages'),
      stSource: hasSource
          ? _source(
              map['stSource'],
              allowGenerationFields: allowGenerationFields,
            )
          : null,
    );
    if (preset.stSource?.promptIdentifiers != null &&
        (!hasOrders || preset.promptOrders.isEmpty)) {
      throw const FormatException();
    }
    return migrateStPresetOrders(preset);
  }

  static PresetPromptOrder _order(Object? value) {
    final map = jsonObject(value, {'id', 'ownerId', 'entries'});
    return PresetPromptOrder(
      id: jsonString(map, 'id'),
      ownerId: jsonOptional<String>(map, 'ownerId'),
      entries: [
        for (final value in jsonList(map, 'entries')) _orderEntry(value),
      ],
    );
  }

  static PresetPromptOrderEntry _orderEntry(Object? value) {
    final map = jsonObject(value, {'promptId', 'enabled'});
    return PresetPromptOrderEntry(
      promptId: jsonString(map, 'promptId'),
      enabled: jsonBool(map, 'enabled'),
    );
  }

  static StPresetSource? _source(
    Object? value, {
    required bool allowGenerationFields,
  }) {
    if (value == null) {
      return null;
    }
    final hasBindingVersion =
        allowGenerationFields &&
        value is Map<String, dynamic> &&
        value.containsKey('bindingVersion');
    final hasIdentifiers =
        allowGenerationFields &&
        value is Map<String, dynamic> &&
        value.containsKey('promptIdentifiers');
    final map = jsonObject(value, {
      'document',
      'promptIds',
      'characterId',
      if (hasBindingVersion) 'bindingVersion',
      if (hasIdentifiers) 'promptIdentifiers',
    });
    final source = StPresetSource(
      document: jsonString(map, 'document'),
      promptIds: jsonList(map, 'promptIds').map((value) {
        if (value is! String) {
          throw const FormatException();
        }
        return value;
      }).toList(),
      characterId: jsonOptional<String>(map, 'characterId'),
      bindingVersion: hasBindingVersion
          ? jsonEnum(StPresetBindingVersion.values, map, 'bindingVersion')
          : StPresetBindingVersion.normalOnly,
      promptIdentifiers: hasIdentifiers
          ? _identifiers(map['promptIdentifiers'])
          : null,
    );
    validateSource(source);
    return source;
  }

  static Map<String, String?> _identifiers(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.values.any((item) => item != null && item is! String)) {
      throw const FormatException();
    }
    return value.cast<String, String?>();
  }

  static void validateSource(StPresetSource? source) {
    if (source == null) {
      return;
    }
    if (source.document.isEmpty ||
        source.promptIds.toSet().length != source.promptIds.length ||
        source.promptIds.any((id) => !ResourceCatalogLimits.validId(id)) ||
        (source.promptIdentifiers?.keys.any(
              (id) => !ResourceCatalogLimits.validId(id),
            ) ??
            false) ||
        (source.characterId != null &&
            (source.characterId!.isEmpty ||
                source.characterId!.length > StPresetSource.maxCharacterId))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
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

  static PresetPrompt _prompt(
    Object? value, {
    required bool allowGenerationFields,
  }) {
    final hasTriggers =
        allowGenerationFields &&
        value is Map<String, dynamic> &&
        value.containsKey('generationTriggers');
    final map = jsonObject(value, {
      'id',
      'name',
      'slot',
      'role',
      'content',
      'enabled',
      'depth',
      'order',
      'cardOverride',
      if (hasTriggers) 'generationTriggers',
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
      generationTriggers: hasTriggers
          ? _generationTriggers(map)
          : const PresetGenerationTriggers.unrestricted(),
    );
  }

  static PresetGenerationTriggers _generationTriggers(
    Map<String, dynamic> map,
  ) {
    final modes = <PromptGenerationMode>{};
    for (final name in jsonStrings(
      map,
      'generationTriggers',
      max: PromptGenerationMode.values.length,
    )) {
      final mode = PromptGenerationMode.values
          .where((mode) => mode.name == name)
          .firstOrNull;
      if (mode == null || !modes.add(mode)) throw const FormatException();
    }
    if (modes.isEmpty) throw const FormatException();
    return PresetGenerationTriggers.only(modes);
  }

  static Map<String, Object?>? _extraSampling(SamplingParameters value) {
    final extra = {
      if (value.topK != null) 'topK': value.topK,
      if (value.minP != null) 'minP': value.minP,
      if (value.repetitionPenalty != null)
        'repetitionPenalty': value.repetitionPenalty,
      if (value.stop != null) 'stop': value.stop,
      if (value.seed != null) 'seed': value.seed,
    };
    return extra.isEmpty ? null : extra;
  }

  /// 只含已设置项；空对象或未知键视为损坏。
  static SamplingParameters _readExtraSampling(Object? value) {
    const keys = {'topK', 'minP', 'repetitionPenalty', 'stop', 'seed'};
    if (value is! Map<String, dynamic> ||
        value.isEmpty ||
        !value.keys.every(keys.contains) ||
        value.values.any((item) => item == null)) {
      throw const FormatException();
    }
    return SamplingParameters(
      topK: jsonOptional<int>(value, 'topK'),
      minP: _number(value, 'minP'),
      repetitionPenalty: _number(value, 'repetitionPenalty'),
      stop: value.containsKey('stop')
          ? jsonStrings(value, 'stop', max: SamplingParameters.maxStopSequences)
          : null,
      seed: jsonOptional<int>(value, 'seed'),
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
