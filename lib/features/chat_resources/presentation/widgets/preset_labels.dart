// 预设条目在界面上的称呼与一行说明，列表与编辑页共用。
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/preset_order_projection.dart';

String presetSlotLabel(PresetSlot slot, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (slot) {
    PresetSlot.main => tr('主提示', 'Main Prompt'),
    PresetSlot.loreBefore => tr('世界书（前）', 'Worldbook (Before)'),
    PresetSlot.persona => tr('用户人设', 'User Persona'),
    PresetSlot.description => tr('角色描述', 'Character Description'),
    PresetSlot.personality => tr('角色性格', 'Character Personality'),
    PresetSlot.scenario => tr('场景', 'Scenario'),
    PresetSlot.loreAfter => tr('世界书（后）', 'Worldbook (After)'),
    PresetSlot.examples => tr('示例对话', 'Example Dialogue'),
    PresetSlot.history => tr('对话记录', 'Chat History'),
    PresetSlot.postHistory => tr('后置指令', 'Post-History Instructions'),
  };
}

/// What a slot sends, for prompts that have no text of their own to show.
String presetSlotSource(PresetSlot slot, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (slot) {
    PresetSlot.main => tr(
      '角色卡自带主提示时，可用它替换这里的内容。',
      "Replaced by the character card's main prompt when present.",
    ),
    PresetSlot.postHistory => tr(
      '角色卡自带后置指令时，可用它替换这里的内容。',
      "Replaced by the character card's post-history instructions when present.",
    ),
    PresetSlot.loreBefore || PresetSlot.loreAfter => tr(
      '发送时填入会话命中的世界书词条。',
      'Filled with matched worldbook entries when sending.',
    ),
    PresetSlot.persona => tr(
      '发送时填入当前人设的描述。',
      'Filled with the current persona description when sending.',
    ),
    PresetSlot.description => tr(
      '发送时填入角色卡的描述。',
      'Filled with the character card description when sending.',
    ),
    PresetSlot.personality => tr(
      '发送时填入角色卡的性格。',
      'Filled with the character card personality when sending.',
    ),
    PresetSlot.scenario => tr(
      '发送时填入角色卡的场景。',
      'Filled with the character card scenario when sending.',
    ),
    PresetSlot.examples => tr(
      '发送时填入角色卡的示例对话。',
      'Filled with the character card example dialogue when sending.',
    ),
    PresetSlot.history => tr(
      '发送时填入开场白与对话，始终启用。',
      'Filled with greetings and chat history. Always enabled.',
    ),
  };
}

String presetGenerationModeLabel(PromptGenerationMode mode, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (mode) {
    PromptGenerationMode.normal => tr('普通发送', 'Normal'),
    PromptGenerationMode.regenerate => tr('重新生成', 'Regenerate'),
    PromptGenerationMode.continueReply => tr('续写', 'Continue'),
    PromptGenerationMode.impersonate => tr('帮我回复', 'Impersonate'),
  };
}

/// When, where and as whom a prompt is sent, in a few words.
String presetPromptSummary(PresetPrompt prompt, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final slot = prompt.slot;
  final slotLabel = slot == null ? null : presetSlotLabel(slot, s);
  final modes = prompt.generationTriggers.modes;
  final modeLabels = PromptGenerationMode.values
      .where(modes.contains)
      .map((mode) => presetGenerationModeLabel(mode, s));
  final sep = s?.isEnglish == true ? ', ' : '、';
  return [
    if (modes.isNotEmpty && modes.length < PromptGenerationMode.values.length)
      tr('仅${modeLabels.join(sep)}', 'Only: ${modeLabels.join(sep)}'),
    if (slotLabel != null && slotLabel != prompt.name) slotLabel,
    if (slot == null) tr('自定义', 'Custom'),
    if (prompt.depth case final depth?)
      tr('插入对话，深度 $depth', 'In-chat, depth $depth'),
    if (slot != PresetSlot.history)
      switch (prompt.role) {
        PromptRole.system => null,
        PromptRole.user => tr('以用户身份', 'As User'),
        PromptRole.assistant => tr('以角色身份', 'As Assistant'),
      },
  ].nonNulls.join(' · ');
}

String presetSummary(Preset preset, [NyxStrings? s]) {
  final prompts = presetEditorPrompts(preset);
  final enabled = prompts.where((prompt) => prompt.enabled).length;
  final promptWord = prompts.length == 1 ? 'prompt' : 'prompts';
  return s?.text(
        '启用 $enabled / ${prompts.length} 条提示词',
        '$enabled / ${prompts.length} $promptWord enabled',
      ) ??
      '启用 $enabled / ${prompts.length} 条提示词';
}
