// 描述一次宏展开可引用的名字、文本取值以及时间、随机来源。
import 'dart:math';

/// Everything a `{{macro}}` may refer to while one text is being expanded.
///
/// [values] maps a [MacroValue] name to raw text. That text may itself contain
/// macros; it is expanded when the value is used. A known name without an
/// entry expands to nothing, so an unset field never leaks its placeholder.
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

  /// Every spelling a card may use, mapped to its canonical name.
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
