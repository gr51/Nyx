// 仅以当前会话的编辑正则改写正文，不加载生成配置或执行世界书与预设。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../models/chat_message_part.dart';
import '../models/chat_resource_selection.dart';

Future<String> rewriteChatMessageEdit({
  required String text,
  required ChatMessagePart part,
  required List<String> ruleIds,
  required ResourceCatalogRepository? resources,
  required RegexMatcher? matcher,
  required MacroContext macros,
  ChatResourceSelection? selection,
}) async {
  if (ruleIds.isEmpty && selection?.usesPresetRegex != true) return text;
  if (resources == null) {
    throw const ResourceCatalogException(ResourceCatalogIssue.load);
  }
  final source = await resources.read();
  final catalog = selection?.effectiveCatalog(source) ?? source;
  final placement = part == ChatMessagePart.user
      ? RegexPlacement.userInput
      : RegexPlacement.aiOutput;
  final rules = <RegexRule>[];
  final ids = selection?.usesPresetRegex == true
      ? selection!.effectiveRegexIds(catalog)
      : ruleIds;
  for (final id in ids) {
    final matches = catalog.regexRules.where((rule) => rule.id == id);
    if (matches.isEmpty) {
      throw const ResourceCatalogException(ResourceCatalogIssue.load);
    }
    final rule = matches.single;
    if (regexRuleApplies(
      rule,
      stage: RegexStage.message,
      placement: placement,
      isEdit: true,
    )) {
      rules.add(rule);
    }
  }
  if (rules.isEmpty) return text;
  if (matcher == null) throw const RegexFailure(RegexFailureKind.timeout);
  return RegexRewriter(matcher).rewriteOne(
    text,
    rules,
    stage: RegexStage.message,
    placement: placement,
    isEdit: true,
    macros: macros,
  );
}
