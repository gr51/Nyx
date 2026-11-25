// 定义正则规则读取哪类文本、改写落在哪里，以及查找式里的宏如何处理。

/// Whose text a rule reads.
enum RegexPlacement { userInput, aiOutput, worldInfo }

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
