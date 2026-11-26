// 正则规则在界面上的称呼和一行说明，列表与编辑页共用。
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';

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
