// 定义正则的安全执行目标、来源目标与类型、执行顺序，以及范围、宏和阶段选项。

/// Whose text a rule reads. Reasoning never shares the assistant body target.
enum RegexPlacement { userInput, aiOutput, slashCommand, worldInfo, reasoning }

/// Known ST targets and their runtime equivalents. Unknown source codes stay
/// in scriptSource rather than becoming executable targets.
enum RegexScriptPlacement {
  userInput(1, RegexPlacement.userInput),
  aiOutput(2, RegexPlacement.aiOutput),
  slashCommand(3, RegexPlacement.slashCommand),
  worldInfo(5, RegexPlacement.worldInfo),
  reasoning(6, RegexPlacement.reasoning);

  const RegexScriptPlacement(this.code, this.executionPlacement);
  final int code;
  final RegexPlacement executionPlacement;

  static RegexScriptPlacement fromExecution(RegexPlacement placement) =>
      values.firstWhere((value) => value.executionPlacement == placement);
}

/// A source category, not permission to use the script in a conversation.
enum RegexScriptType {
  global(0),
  scoped(1),
  preset(2),
  unknown(-1);

  const RegexScriptType(this.code);
  final int code;
}

enum RegexExecutionOrder {
  /// Existing sessions retain the order of their explicitly bound resources.
  resourceList,

  /// Stable within each category; never implicitly selects other resources.
  globalPresetScoped,
}

/// What a rule's result takes the place of.
enum RegexScope {
  /// The message itself, as it is kept from then on.
  message,

  /// Only what is shown; the message and what is sent stay as they are.
  display,

  /// Only what is sent.
  prompt,

  /// What is shown and what is sent, but not the message as kept.
  displayAndPrompt,
}

/// What becomes of macros written in the pattern before it is compiled.
enum RegexMacroMode {
  /// Left as written.
  none,

  /// Replaced by their values, which may themselves be pattern syntax.
  raw,

  /// Replaced by their values, matched literally.
  escaped,
}

enum RegexDestination {
  display(RegexStage.display),
  prompt(RegexStage.prompt);

  const RegexDestination(this.stage);
  final RegexStage stage;
}

/// When a rule is asked to run.
enum RegexStage {
  /// A message is about to be kept: the user's on sending, the reply's once
  /// it is complete.
  message,

  /// A message is about to be shown.
  display,

  /// The request is being put together.
  prompt,
}
