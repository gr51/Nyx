// 集中正则规则用语与安全错误提示，供列表、编辑和导入预览共用。
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/regex_pattern.dart';

String regexPatternProblemMessage(RegexPatternProblem problem, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final sep = s?.isEnglish == true ? ', ' : '、';
  final flags = problem.flags.runes.map((cp) => _flagLabel(cp, s)).join(sep);
  return switch (problem.issue) {
    RegexPatternIssue.unsupportedFlags => tr(
      'Nyx 不支持正则标志：$flags',
      'Unsupported regex flags: $flags',
    ),
    RegexPatternIssue.duplicateFlags => tr(
      '正则标志重复：$flags',
      'Duplicate regex flags: $flags',
    ),
    RegexPatternIssue.invalidFlags => tr(
      '无效的正则标志：$flags',
      'Invalid regex flags: $flags',
    ),
    RegexPatternIssue.invalidSyntax => tr(
      '不是有效的正则表达式',
      'Not a valid regular expression',
    ),
  };
}

String regexImportPatternNotice(RegexPatternProblem problem, [NyxStrings? s]) =>
    s?.text(
      '${regexPatternProblemMessage(problem, s)} · 修正后再启用',
      '${regexPatternProblemMessage(problem, s)} · Fix before enabling',
    ) ??
    '${regexPatternProblemMessage(problem)} · 修正后再启用';

// An unknown flag may be a control or bidi character from an imported file.
String _flagLabel(int codePoint, [NyxStrings? s]) => switch (codePoint) {
  0x20 => s?.text('空格', 'space') ?? '空格',
  >= 0x21 && <= 0x7e => String.fromCharCode(codePoint),
  _ => 'U+${codePoint.toRadixString(16).toUpperCase().padLeft(4, '0')}',
};

const regexPlacementOptions = [
  (RegexPlacement.userInput, '用户输入'),
  (RegexPlacement.aiOutput, '角色回复'),
  (RegexPlacement.slashCommand, '斜杠命令文本'),
  (RegexPlacement.worldInfo, '世界书'),
  (RegexPlacement.reasoning, '推理文本'),
];

List<(RegexPlacement, String)> regexPlacementOptionsFor([NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return [
    (RegexPlacement.userInput, tr('用户输入', 'User Input')),
    (RegexPlacement.aiOutput, tr('角色回复', 'AI Output')),
    (RegexPlacement.slashCommand, tr('斜杠命令文本', 'Slash Command')),
    (RegexPlacement.worldInfo, tr('世界书', 'Worldbook')),
    (RegexPlacement.reasoning, tr('推理文本', 'Reasoning')),
  ];
}

const regexScopeOptions = [
  (RegexScope.display, '仅显示'),
  (RegexScope.prompt, '仅发送'),
  (RegexScope.displayAndPrompt, '显示与发送'),
  (RegexScope.message, '改写消息本身'),
];

List<(RegexScope, String)> regexScopeOptionsFor([NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return [
    (RegexScope.display, tr('仅显示', 'Display Only')),
    (RegexScope.prompt, tr('仅发送', 'Prompt Only')),
    (RegexScope.displayAndPrompt, tr('显示与发送', 'Display & Prompt')),
    (RegexScope.message, tr('改写消息本身', 'Rewrite Message')),
  ];
}

const regexMacroOptions = [
  (RegexMacroMode.none, '保持原样'),
  (RegexMacroMode.raw, '换成取值'),
  (RegexMacroMode.escaped, '换成取值并按原文匹配'),
];

List<(RegexMacroMode, String)> regexMacroOptionsFor([NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return [
    (RegexMacroMode.none, tr('保持原样', 'Keep as-is')),
    (RegexMacroMode.raw, tr('换成取值', 'Substitute raw value')),
    (RegexMacroMode.escaped, tr('换成取值并按原文匹配', 'Substitute & escape')),
  ];
}

/// What a rule rewrites and whose text it reads, in a few words.
String regexRuleSummary(RegexRule rule, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final sep = s?.isEnglish == true ? ', ' : '、';
  return [
    if (!rule.enabled) tr('停用', 'Disabled'),
    regexScopeOptionsFor(s).firstWhere((option) => option.$1 == rule.scope).$2,
    if (rule.placements.isEmpty)
      tr('未选文本', 'No targets selected')
    else
      [
        for (final (placement, label) in regexPlacementOptionsFor(s))
          if (rule.placements.contains(placement)) label,
      ].join(sep),
  ].join(' · ');
}
