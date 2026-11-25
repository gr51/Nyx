// 编码受支持的酒馆预设字段，不接触目录、连接、界面或文件目的地。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../../domain/services/preset_rules.dart';

abstract final class StPresetExporter {
  static const maxBytes = 2 * 1024 * 1024;
  static const _identifiers = <PresetSlot, String>{
    PresetSlot.main: 'main',
    PresetSlot.loreBefore: 'worldInfoBefore',
    PresetSlot.persona: 'personaDescription',
    PresetSlot.description: 'charDescription',
    PresetSlot.personality: 'charPersonality',
    PresetSlot.scenario: 'scenario',
    PresetSlot.loreAfter: 'worldInfoAfter',
    PresetSlot.examples: 'dialogueExamples',
    PresetSlot.history: 'chatHistory',
    PresetSlot.postHistory: 'jailbreak',
  };
  static Uint8List encode(Preset preset) {
    final problem = checkPreset(preset);
    if (problem != null) {
      throw ResourceExportException(
        problem == PresetProblem.tooLarge
            ? ResourceExportIssue.tooLarge
            : ResourceExportIssue.unsupported,
      );
    }
    if (!ResourceCatalogLimits.validLabel(
      preset.name,
      ResourceCatalogLimits.name,
    )) {
      throw const ResourceExportException(ResourceExportIssue.unsupported);
    }
    final identifiers = <String>[];
    final used = <String>{};
    for (final prompt in preset.prompts) {
      final id = _identifiers[prompt.slot] ?? prompt.id;
      if ((prompt.slot == null && _identifiers.containsValue(id)) ||
          !used.add(id)) {
        throw const ResourceExportException(ResourceExportIssue.unsupported);
      }
      identifiers.add(id);
    }
    final sampling = preset.sampling;
    final document = <String, Object?>{
      'prompts': [
        for (var index = 0; index < preset.prompts.length; index++)
          _prompt(preset.prompts[index], identifiers[index]),
      ],
      'prompt_order': [
        {
          'character_id': 100001,
          'order': [
            for (var index = 0; index < preset.prompts.length; index++)
              {
                'identifier': identifiers[index],
                'enabled': preset.prompts[index].enabled,
              },
          ],
        },
      ],
      'new_chat_prompt': preset.newChatPrompt,
      'new_example_chat_prompt': preset.newExampleChatPrompt,
      'squash_system_messages': preset.squashSystemMessages,
      if (sampling.temperature != null) 'temperature': sampling.temperature,
      if (sampling.topP != null) 'top_p': sampling.topP,
      if (sampling.frequencyPenalty != null)
        'frequency_penalty': sampling.frequencyPenalty,
      if (sampling.presencePenalty != null)
        'presence_penalty': sampling.presencePenalty,
      if (sampling.maxTokens != null) 'openai_max_tokens': sampling.maxTokens,
    };
    final bytes = utf8.encode(jsonEncode(document));
    if (bytes.length > maxBytes) {
      throw const ResourceExportException(ResourceExportIssue.tooLarge);
    }
    return Uint8List.fromList(bytes);
  }

  static Map<String, Object?> _prompt(PresetPrompt prompt, String identifier) =>
      {
        'identifier': identifier,
        'name': prompt.name,
        'role': prompt.role.name,
        'content': prompt.hasContent ? prompt.content : '',
        'system_prompt': prompt.slot != null,
        'marker': !prompt.hasContent,
        'injection_position': prompt.depth == null ? 0 : 1,
        if (prompt.depth != null) 'injection_depth': prompt.depth,
        'injection_order': prompt.order,
        'forbid_overrides': !prompt.cardOverride,
      };
}
