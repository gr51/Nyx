// 导出原生预设，或将编辑增量回写 ST 归档以保持未编辑字段及角色顺序。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../../domain/services/preset_rules.dart';
import 'st_preset_document.dart';
import 'st_preset_fields.dart';
import 'st_preset_merge.dart';
import 'st_preset_writer.dart';

abstract final class StPresetExporter {
  static const maxBytes = StPresetSource.maxBytes;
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
    if (preset.stSource != null) {
      try {
        final merged = mergeStPreset(preset);
        final original = StPresetDocument.readDocument(preset.stSource!);
        final bytes = utf8.encode(writeStPresetChanges(
          preset.stSource!.document,
          original,
          merged.document,
          orderTemplates: merged.orderTemplates,
        ));
        StPresetDocument.read(bytes);
        return Uint8List.fromList(bytes);
      } on ResourceImportException catch (error) {
        throw ResourceExportException(
          error.issue == ResourceImportIssue.tooLarge
              ? ResourceExportIssue.tooLarge
              : ResourceExportIssue.unsupported,
        );
      }
    }
    final identifiers = <String>[];
    final used = <String>{};
    for (final prompt in preset.prompts) {
      final id = stPresetIdentifiers[prompt.slot] ?? prompt.id;
      if ((prompt.slot == null && stPresetSlots.containsKey(id)) ||
          !used.add(id)) {
        throw const ResourceExportException(ResourceExportIssue.unsupported);
      }
      identifiers.add(id);
    }
    final sampling = preset.sampling;
    final document = <String, Object?>{
      'prompts': [
        for (var index = 0; index < preset.prompts.length; index++)
          stPromptDocument(preset.prompts[index], identifiers[index]),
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
      if (sampling.topK != null) 'top_k': sampling.topK,
      if (sampling.minP != null) 'min_p': sampling.minP,
      if (sampling.repetitionPenalty != null)
        'repetition_penalty': sampling.repetitionPenalty,
      if (sampling.stop != null) 'stopping_strings': sampling.stop,
      if (sampling.seed != null) 'seed': sampling.seed,
      if (preset.contextTokens != null) 'openai_max_context': preset.contextTokens,
    };
    final bytes = utf8.encode(jsonEncode(document));
    if (bytes.length > maxBytes) {
      throw const ResourceExportException(ResourceExportIssue.tooLarge);
    }
    return Uint8List.fromList(bytes);
  }
}
