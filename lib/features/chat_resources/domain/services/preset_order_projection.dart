// 从通用顺序组生成请求及编辑视图，并把编辑合回共享定义。
import '../models/preset_prompt.dart';
import '../models/preset_prompt_order.dart';
import '../models/prompt_generation_mode.dart';
import '../models/resource_catalog_snapshot.dart';

PresetPromptOrder? presetOrderForOwner(Preset preset, String? ownerId) =>
    (ownerId == null
        ? null
        : preset.promptOrders
              .where((order) => order.ownerId == ownerId)
              .firstOrNull) ??
    preset.promptOrders
        .where((order) => order.id == preset.defaultPromptOrderId)
        .firstOrNull;

List<PresetPrompt> presetEditorPrompts(Preset preset) => _orderedPrompts(
  preset,
  preset.promptOrders
      .where(
        (order) =>
            order.id ==
            (preset.selectedPromptOrderId ?? preset.defaultPromptOrderId),
      )
      .firstOrNull,
);

List<PresetPrompt> presetRequestPrompts(
  Preset preset, {
  String? ownerId,
  PromptGenerationMode? generationMode,
}) => _forGeneration(
  preset.requestPrompts ??
      _orderedPrompts(preset, presetOrderForOwner(preset, ownerId)),
  generationMode,
);

/// Shared definitions remain canonical when this request view is persisted.
/// Only requestPrompts carries owner switches and generation filtering.
Preset projectPresetForOwner(
  Preset preset, {
  required String? ownerId,
  PromptGenerationMode? generationMode,
}) {
  final prompts = _orderedPrompts(preset, presetOrderForOwner(preset, ownerId));
  return preset.copyWith(
    requestPrompts: _forGeneration(prompts, generationMode),
  );
}

List<PresetPrompt> _forGeneration(
  List<PresetPrompt> prompts,
  PromptGenerationMode? mode,
) => mode == null
    ? prompts
    : [
        for (final prompt in prompts)
          prompt.generationTriggers.matches(mode)
              ? prompt
              : prompt.copyWith(enabled: false),
      ];

List<PresetPrompt> _orderedPrompts(Preset preset, PresetPromptOrder? order) {
  if (order == null) return preset.prompts;
  final definitions = {for (final prompt in preset.prompts) prompt.id: prompt};
  final placed = <String>{};
  return [
    for (final entry in order.entries)
      if (definitions[entry.promptId] case final prompt?)
        if (placed.add(prompt.id)) prompt.copyWith(enabled: entry.enabled),
    for (final prompt in preset.prompts)
      if (!placed.contains(prompt.id)) prompt.copyWith(enabled: false),
  ];
}

Preset mergePresetEditorPrompts(Preset preset, List<PresetPrompt> edited) {
  if (preset.promptOrders.isEmpty) return preset.copyWith(prompts: edited);
  final selected = preset.selectedPromptOrderId ?? preset.defaultPromptOrderId;
  final before = presetEditorPrompts(preset);
  final old = {for (final prompt in preset.prompts) prompt.id: prompt};
  final current = {for (final prompt in edited) prompt.id: prompt};
  final changedOrder =
      before.length != edited.length ||
      Iterable.generate(edited.length).any(
        (i) =>
            before[i].id != edited[i].id ||
            before[i].enabled != edited[i].enabled,
      );
  return preset.copyWith(
    prompts: [
      for (final prompt in preset.prompts)
        if (current[prompt.id] case final value?)
          value.copyWith(enabled: prompt.enabled),
      for (final prompt in edited)
        if (!old.containsKey(prompt.id)) prompt,
    ],
    promptOrders: [
      for (final order in preset.promptOrders)
        if (order.id == selected && changedOrder)
          order.copyWith(
            entries: [
              for (final prompt in edited)
                PresetPromptOrderEntry(
                  promptId: prompt.id,
                  enabled: prompt.enabled,
                ),
            ],
          )
        else
          order.copyWith(
            entries: [
              for (final entry in order.entries)
                if (current.containsKey(entry.promptId)) entry,
            ],
          ),
    ],
  );
}
