// 编译已选用的正则执行列表：保持旧列表顺序或稳定分组，并排除仅供往返的脚本。
import '../models/regex_rule_options.dart';
import '../models/resource_catalog_limits.dart';
import '../models/resource_catalog_snapshot.dart';
import 'regex_matcher.dart';

/// Only already selected/authorized resources belong here; type is not a
/// selection mechanism and this never loads external scripts.
List<RegexRule> compileRegexScripts(
  List<RegexRule> rules, {
  RegexExecutionOrder order = RegexExecutionOrder.resourceList,
}) {
  if (rules.length > ResourceCatalogLimits.resourcesPerKind) {
    throw const RegexFailure(RegexFailureKind.tooLarge);
  }
  final executable = rules.where((rule) => rule.canExecute).toList();
  return List.unmodifiable(switch (order) {
    RegexExecutionOrder.resourceList => executable,
    RegexExecutionOrder.globalPresetScoped => [
      for (final type in const [
        RegexScriptType.global,
        RegexScriptType.preset,
        RegexScriptType.scoped,
      ])
        for (final rule in executable)
          if (rule.scriptType == type) rule,
    ],
  });
}
