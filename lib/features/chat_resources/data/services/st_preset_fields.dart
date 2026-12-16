// 集中定义 Nyx 已支持的 ST 字段和槽位标识，供投影及导出共用。
import '../../domain/models/preset_prompt.dart';
import '../../domain/models/prompt_generation_mode.dart';

final stPresetGenerationModes = Map<String, PromptGenerationMode>.unmodifiable(
  {for (final mode in PromptGenerationMode.values) mode.externalName: mode},
);

List<String> stPresetTriggerNames(PresetGenerationTriggers triggers) => [
  for (final mode in PromptGenerationMode.values)
    if (triggers.modes.contains(mode)) mode.externalName,
];

const stPresetSlots = <String, PresetSlot>{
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

final stPresetIdentifiers = {
  for (final entry in stPresetSlots.entries) entry.value: entry.key,
};

const stPresetDocumentFields = {
  'prompts', 'prompt_order', 'temperature', 'top_p', 'frequency_penalty',
  'presence_penalty', 'openai_max_tokens', 'openai_max_context', 'new_chat_prompt',
  'new_example_chat_prompt', 'squash_system_messages', 'top_k', 'min_p',
  'repetition_penalty', 'seed', ...stPresetStopFields,
};

/// 停止序列的两种写法；读取时优先 stopping_strings。
const stPresetStopFields = ['stopping_strings', 'stop'];

/// 原文已有的停止序列键，没有时写入 stopping_strings。
String stPresetStopKey(Map<String, dynamic> root) => stPresetStopFields
    .firstWhere(root.containsKey, orElse: () => stPresetStopFields.first);

const stPresetPromptFields = {
  'identifier', 'name', 'role', 'content', 'system_prompt', 'marker',
  'injection_position', 'injection_depth', 'injection_order',
  'injection_trigger', 'forbid_overrides',
};

Map<String, dynamic> stPromptDocument(PresetPrompt prompt, String identifier) => {
  'identifier': identifier,
  'name': prompt.name,
  'role': prompt.role.name,
  'content': prompt.hasContent ? prompt.content : '',
  'system_prompt': prompt.slot != null,
  'marker': !prompt.hasContent,
  'injection_position': prompt.depth == null ? 0 : 1,
  if (prompt.depth != null) 'injection_depth': prompt.depth,
  'injection_order': prompt.order,
  if (!prompt.generationTriggers.isUnrestricted)
    'injection_trigger': stPresetTriggerNames(prompt.generationTriggers),
  'forbid_overrides': !prompt.cardOverride,
};
