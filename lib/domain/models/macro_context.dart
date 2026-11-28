// 描述一次宏展开的名字、角色文本、请求模型与输入及词元上限，以及时间和随机来源。
import 'dart:math';

/// Everything a `{{macro}}` may refer to while one text is being expanded.
///
/// [values] maps a [MacroValue] name to raw text. That text may itself contain
/// macros; it is expanded when the value is used. A known name without an
/// entry expands to nothing, so an unset field never leaks its placeholder.
/// Request values ([MacroValue.model], [MacroValue.input], token limits) are
/// literal data, never macro source. Input falls back to lastUserMessage only
/// when absent; an explicitly empty draft stays empty. Limits are non-negative
/// decimal integers of at most 16 digits, or empty when absent/invalid.
final class MacroContext {
  MacroContext({
    required this.charName,
    this.userName = defaultUserName,
    Map<String, String> values = const {},
    this.now = DateTime.now,
    this.random,
    this.stableSeed = '',
    this.repeatable = false,
  }) : values = Map.unmodifiable(values);

  /// Used while the user has not chosen a persona.
  static const defaultUserName = 'User';

  final String charName;
  final String userName;
  final Map<String, String> values;
  final DateTime Function() now;

  /// Source for `{{random}}` and `{{roll}}`; chosen by [repeatable] when null.
  final Random? random;

  /// Keeps `{{pick}}` choices stable within one conversation.
  final String stableSeed;

  /// Makes `{{random}}` and `{{roll}}` depend on [stableSeed] and the text
  /// alone, for text that is expanded again on every display.
  final bool repeatable;

  MacroContext withValues(Map<String, String> extra) => MacroContext(
    charName: charName,
    userName: userName,
    values: {...values, ...extra},
    now: now,
    random: random,
    stableSeed: stableSeed,
    repeatable: repeatable,
  );
}

/// Canonical names of text values, written in lower case.
abstract final class MacroValue {
  static const persona = 'persona';
  static const description = 'description';
  static const personality = 'personality';
  static const scenario = 'scenario';
  static const charPrompt = 'charprompt';
  static const charInstruction = 'charinstruction';
  static const messageExamples = 'mesexamplesraw';
  static const depthPrompt = 'chardepthprompt';
  static const creatorNotes = 'creatornotes';
  static const greeting = 'greeting';
  static const charVersion = 'charversion';
  static const original = 'original';
  static const lastMessage = 'lastmessage';
  static const lastUserMessage = 'lastusermessage';
  static const lastCharMessage = 'lastcharmessage';
  static const model = 'model';
  static const input = 'input';
  static const maxPrompt = 'maxprompt';
  static const maxResponse = 'maxresponse';

  /// Spellings of recursively expanded text values, mapped to canonical names.
  /// Literal request values are resolved separately by the expander.
  static const aliases = <String, String>{
    persona: persona,
    description: description,
    'chardescription': description,
    personality: personality,
    'charpersonality': personality,
    scenario: scenario,
    'charscenario': scenario,
    charPrompt: charPrompt,
    charInstruction: charInstruction,
    'charjailbreak': charInstruction,
    messageExamples: messageExamples,
    'mesexamples': messageExamples,
    depthPrompt: depthPrompt,
    creatorNotes: creatorNotes,
    'charcreatornotes': creatorNotes,
    greeting: greeting,
    'charfirstmessage': greeting,
    charVersion: charVersion,
    'version': charVersion,
    'char_version': charVersion,
    original: original,
    lastMessage: lastMessage,
    lastUserMessage: lastUserMessage,
    lastCharMessage: lastCharMessage,
  };
}
