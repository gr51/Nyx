// 提供新建预设的标准条目与检查预设结构的规则，供编辑、导入和存储共用。
import '../models/preset_prompt.dart';
import '../models/preset_source_archive.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';

const defaultNewChatPrompt = '[开始新的对话]';
const defaultNewExampleChatPrompt = '[示例对话]';
const _defaultMainPrompt =
    '扮演 {{char}}，与 {{user}} 对话。只写 {{char}} 的回复，不要替 {{user}} 行动或发言。';

/// The prompts a new preset starts from: every slot once, in the usual order.
List<PresetPrompt> standardPresetPrompts() => const [
  PresetPrompt(
    id: 'main',
    name: '主提示',
    slot: PresetSlot.main,
    content: _defaultMainPrompt,
  ),
  PresetPrompt(id: 'loreBefore', name: '世界书（前）', slot: PresetSlot.loreBefore),
  PresetPrompt(id: 'persona', name: '用户人设', slot: PresetSlot.persona),
  PresetPrompt(id: 'description', name: '角色描述', slot: PresetSlot.description),
  PresetPrompt(id: 'personality', name: '角色性格', slot: PresetSlot.personality),
  PresetPrompt(id: 'scenario', name: '场景', slot: PresetSlot.scenario),
  PresetPrompt(id: 'loreAfter', name: '世界书（后）', slot: PresetSlot.loreAfter),
  PresetPrompt(id: 'examples', name: '示例对话', slot: PresetSlot.examples),
  PresetPrompt(id: 'history', name: '对话记录', slot: PresetSlot.history),
  PresetPrompt(id: 'postHistory', name: '后置指令', slot: PresetSlot.postHistory),
];

/// A draft with the standard prompts, ready to be named and saved.
Preset newPresetDraft({required String id, String name = ''}) => Preset(
  id: id,
  name: name,
  prompts: standardPresetPrompts(),
  newChatPrompt: defaultNewChatPrompt,
  newExampleChatPrompt: defaultNewExampleChatPrompt,
  squashSystemMessages: true,
);

/// Lays out a request while no preset is chosen. Never stored.
final Preset standardPreset = newPresetDraft(id: 'standard');

enum PresetProblem { invalid, tooLarge }

/// Finds what keeps [preset] from being stored or sent, or null when it is
/// sound. The name and identity of the preset itself are checked elsewhere.
PresetProblem? checkPreset(Preset preset) {
  final source = preset.sourceArchive;
  if (source != null) {
    if (source.document.isEmpty ||
        source.promptIds.toSet().length != source.promptIds.length ||
        source.promptIds.any((id) => !ResourceCatalogLimits.validId(id)) ||
        (source.characterId != null &&
            (source.characterId!.isEmpty ||
                source.characterId!.length >
                    PresetSourceArchive.maxCharacterId))) {
      return PresetProblem.invalid;
    }
    final bindings = source.promptIdentifiers;
    if (bindings != null &&
        bindings.keys.any((id) => !ResourceCatalogLimits.validId(id))) {
      return PresetProblem.invalid;
    }
  }
  final prompts = preset.prompts;
  final ids = <String>{};
  final slots = <PresetSlot>{};
  for (final prompt in prompts) {
    final slot = prompt.slot;
    final depth = prompt.depth;
    if (!ResourceCatalogLimits.validId(prompt.id) ||
        !ids.add(prompt.id) ||
        !ResourceCatalogLimits.validStoredLabel(prompt.name) ||
        prompt.content.contains('\u0000') ||
        (slot != null && !slots.add(slot)) ||
        (depth != null &&
            (depth < 0 ||
                depth > PresetPrompt.maxDepth ||
                !(slot?.allowsDepth ?? true))) ||
        prompt.order < 0 ||
        prompt.order > PresetPrompt.maxOrder ||
        // The conversation must remain available for every generation mode.
        (slot == PresetSlot.history &&
            (!prompt.enabled || !prompt.generationTriggers.isUnrestricted))) {
      return PresetProblem.invalid;
    }
  }
  final orderIds = <String>{};
  final owners = <String?>{};
  final historyId = prompts
      .where((prompt) => prompt.slot == PresetSlot.history)
      .firstOrNull
      ?.id;
  for (final group in preset.promptOrders) {
    final references = <String>{};
    if (!ResourceCatalogLimits.validId(group.id) ||
        !orderIds.add(group.id) ||
        !owners.add(group.ownerId) ||
        (group.ownerId != null &&
            (group.ownerId!.isEmpty ||
                group.ownerId!.length > PresetSourceArchive.maxCharacterId ||
                group.ownerId!.contains('\u0000')))) {
      return PresetProblem.invalid;
    }
    for (final entry in group.entries) {
      if (!ids.contains(entry.promptId) ||
          !references.add(entry.promptId) ||
          (entry.promptId == historyId && !entry.enabled)) {
        return PresetProblem.invalid;
      }
    }
    if (!references.contains(historyId)) return PresetProblem.invalid;
  }
  if (preset.promptOrders.isEmpty
      ? preset.defaultPromptOrderId != null ||
            preset.selectedPromptOrderId != null
      : !orderIds.contains(preset.defaultPromptOrderId) ||
            (preset.selectedPromptOrderId != null &&
                !orderIds.contains(preset.selectedPromptOrderId))) {
    return PresetProblem.invalid;
  }
  for (final heading in [preset.newChatPrompt, preset.newExampleChatPrompt]) {
    if (heading.contains('\u0000')) {
      return PresetProblem.invalid;
    }
  }
  if (!slots.contains(PresetSlot.history) ||
      !preset.sampling.isValid ||
      (preset.contextTokens != null &&
          (preset.contextTokens! < 1 ||
              preset.contextTokens! > ResourceCatalogLimits.contextTokens))) {
    return PresetProblem.invalid;
  }
  return null;
}
