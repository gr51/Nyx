// 由角色卡生成宏展开上下文，并提供会话外展示角色文本的统一入口。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';

import '../models/character_card.dart';

/// The macros one character makes available, such as `{{char}}` and
/// `{{description}}`. [persona] is the user's own description.
MacroContext characterMacros(
  CharacterCard card, {
  String? charName,
  String userName = MacroContext.defaultUserName,
  String persona = '',
  DateTime Function() now = DateTime.now,
  Random? random,
  String stableSeed = '',
  bool repeatable = false,
}) => MacroContext(
  charName: (charName?.trim().isNotEmpty ?? false) ? charName!.trim() : card.name,
  userName: userName,
  now: now,
  random: random,
  stableSeed: stableSeed,
  repeatable: repeatable,
  values: {
    MacroValue.persona: persona,
    MacroValue.description: card.description,
    MacroValue.personality: card.personality,
    MacroValue.scenario: card.scenario,
    MacroValue.charPrompt: card.systemPrompt,
    MacroValue.charInstruction: card.postHistoryInstructions,
    MacroValue.messageExamples: card.messageExample,
    MacroValue.depthPrompt: card.depthPrompt?.prompt ?? '',
    MacroValue.creatorNotes: card.creatorNotes,
    MacroValue.greeting: card.openingMessage,
    MacroValue.charVersion: card.characterVersion,
  },
);

/// Card text as shown outside a conversation, where no persona applies yet.
String previewCharacterText(CharacterCard card, String text) => expandMacros(
  text,
  characterMacros(card, stableSeed: card.id, repeatable: true),
);
