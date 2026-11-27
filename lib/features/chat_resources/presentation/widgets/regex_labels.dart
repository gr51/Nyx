// 集中正则规则用语与安全错误提示，供列表、编辑和导入预览共用。
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/regex_pattern.dart';

String regexPatternProblemMessage(RegexPatternProblem problem) {
  final flags = problem.flags.runes.map(_flagLabel).join('、');
  return switch (problem.issue) {
    RegexPatternIssue.unsupportedFlags => 'Nyx 不支持正则标志：$flags',
    RegexPatternIssue.duplicateFlags => '正则标志重复：$flags',
    RegexPatternIssue.invalidFlags => '无效的正则标志：$flags',
    RegexPatternIssue.invalidSyntax => '不是有效的正则表达式',
  };
}

String regexImportPatternNotice(RegexPatternProblem problem) =>
    '${regexPatternProblemMessage(problem)} · 修正后再启用';

// An unknown flag may be a control or bidi character from an imported file.
String _flagLabel(int codePoint) => switch (codePoint) {
  0x20 => '空格',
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

const regexScopeOptions = [
  (RegexScope.display, '仅显示'),
  (RegexScope.prompt, '仅发送'),
  (RegexScope.displayAndPrompt, '显示与发送'),
  (RegexScope.message, '改写消息本身'),
];

const regexMacroOptions = [
  (RegexMacroMode.none, '保持原样'),
  (RegexMacroMode.raw, '换成取值'),
  (RegexMacroMode.escaped, '换成取值并按原文匹配'),
];

/// What a rule rewrites and whose text it reads, in a few words.
String regexRuleSummary(RegexRule rule) => [
  if (!rule.enabled) '停用',
  regexScopeOptions.firstWhere((option) => option.$1 == rule.scope).$2,
  if (rule.placements.isEmpty)
    '未选文本'
  else
    [
      for (final (placement, label) in regexPlacementOptions)
        if (rule.placements.contains(placement)) label,
    ].join('、'),
].join(' · ');
