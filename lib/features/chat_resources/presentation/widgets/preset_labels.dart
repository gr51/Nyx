// 预设条目在界面上的称呼与一行说明，列表与编辑页共用。
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_snapshot.dart';

String presetSlotLabel(PresetSlot slot) => switch (slot) {
  PresetSlot.main => '主提示',
  PresetSlot.loreBefore => '世界书（前）',
  PresetSlot.persona => '用户人设',
  PresetSlot.description => '角色描述',
  PresetSlot.personality => '角色性格',
  PresetSlot.scenario => '场景',
  PresetSlot.loreAfter => '世界书（后）',
  PresetSlot.examples => '示例对话',
  PresetSlot.history => '对话记录',
  PresetSlot.postHistory => '后置指令',
};

/// What a slot sends, for prompts that have no text of their own to show.
String presetSlotSource(PresetSlot slot) => switch (slot) {
  PresetSlot.main => '角色卡自带主提示时，可用它替换这里的内容。',
  PresetSlot.postHistory => '角色卡自带后置指令时，可用它替换这里的内容。',
  PresetSlot.loreBefore || PresetSlot.loreAfter => '发送时填入会话命中的世界书词条。',
  PresetSlot.persona => '发送时填入当前人设的描述。',
  PresetSlot.description => '发送时填入角色卡的描述。',
  PresetSlot.personality => '发送时填入角色卡的性格。',
  PresetSlot.scenario => '发送时填入角色卡的场景。',
  PresetSlot.examples => '发送时填入角色卡的示例对话。',
  PresetSlot.history => '发送时填入开场白与对话，始终启用。',
};

String presetGenerationModeLabel(PromptGenerationMode mode) => switch (mode) {
  PromptGenerationMode.normal => '普通发送',
  PromptGenerationMode.regenerate => '重新生成',
  PromptGenerationMode.continueReply => '续写',
  PromptGenerationMode.impersonate => '帮我回复',
};

/// When, where and as whom a prompt is sent, in a few words.
String presetPromptSummary(PresetPrompt prompt) {
  final slot = prompt.slot;
  final slotLabel = slot == null ? null : presetSlotLabel(slot);
  final modes = prompt.generationTriggers.modes;
  final modeLabels = PromptGenerationMode.values
      .where(modes.contains)
      .map(presetGenerationModeLabel);
  return [
    if (modes.isNotEmpty && modes.length < PromptGenerationMode.values.length)
      '仅${modeLabels.join('、')}',
    if (slotLabel != null && slotLabel != prompt.name) slotLabel,
    if (slot == null) '自定义',
    if (prompt.depth case final depth?) '插入对话，深度 $depth',
    if (slot != PresetSlot.history)
      switch (prompt.role) {
        PromptRole.system => null,
        PromptRole.user => '以用户身份',
        PromptRole.assistant => '以角色身份',
      },
  ].nonNulls.join(' · ');
}

String presetSummary(Preset preset) {
  final enabled = preset.prompts.where((prompt) => prompt.enabled).length;
  return '启用 $enabled / ${preset.prompts.length} 条提示词';
}
