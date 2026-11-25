// 将目录快照编码成 SillyTavern 可导入的世界书与正则JSON，无文件或UI依赖。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/worldbook_entry.dart';

const stResourceExportMaxBytes = 1048576;
Uint8List exportStResource(CatalogResource resource) {
  // SillyTavern has no flag that preserves Nyx legacy literal replacement.
  // Refuse instead of silently interpreting captures/macros on reimport.
  if (resource is RegexRule && resource.literalReplacement) {
    throw ArgumentError.value(
      resource,
      'resource',
      'Literal replacement cannot be represented',
    );
  }
  final Object value = switch (resource) {
    Worldbook book => _worldbook(book),
    RegexRule rule => _regexRule(rule),
    _ => throw ArgumentError.value(resource.kind, 'resource.kind'),
  };
  final bytes = Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(value)),
  );
  if (bytes.length > stResourceExportMaxBytes) {
    throw const StResourceExportTooLarge();
  }
  return bytes;
}

String stResourceExportFilename(CatalogResource resource) {
  final safe = resource.name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^\.+'), '')
      .trim();
  var end = safe.length > 80 ? 80 : safe.length;
  if (end > 0 && end < safe.length &&
      safe.codeUnitAt(end - 1) >= 0xd800 && safe.codeUnitAt(end - 1) <= 0xdbff) {
    end--;
  }
  final stem = safe.isEmpty ? 'resource' : safe.substring(0, end);
  return '$stem.json';
}

Map<String, Object?> _worldbook(Worldbook book) => {
  'name': book.name,
  'entries': {
    for (var index = 0; index < book.entries.length; index++)
      '$index': _worldbookEntry(book.entries[index], index),
  },
};
Map<String, Object?> _worldbookEntry(WorldbookEntry entry, int uid) {
  final position = switch (entry.position) {
    WorldbookPosition.beforeCharacter => 0,
    WorldbookPosition.afterCharacter => 1,
    WorldbookPosition.atDepth => 4,
    WorldbookPosition.examplesTop => 5,
    WorldbookPosition.examplesBottom => 6,
  };
  return {
    'uid': uid,
    'key': entry.keys,
    'keysecondary': entry.secondaryKeys,
    'comment': entry.name,
    'content': entry.content,
    'constant': entry.constant,
    'selective': entry.secondaryKeys.isNotEmpty,
    'selectiveLogic': switch (entry.logic) {
      WorldbookKeyLogic.andAny => 0,
      WorldbookKeyLogic.notAll => 1,
      WorldbookKeyLogic.notAny => 2,
      WorldbookKeyLogic.andAll => 3,
    },
    'order': entry.order,
    'position': position,
    'depth': entry.depth,
    'role': switch (entry.role) {
      PromptRole.system => 0,
      PromptRole.user => 1,
      PromptRole.assistant => 2,
    },
    'disable': !entry.enabled,
    'useProbability': true,
    'probability': entry.probability,
    if (entry.caseSensitive != null) 'caseSensitive': entry.caseSensitive,
    if (entry.matchWholeWords != null) 'matchWholeWords': entry.matchWholeWords,
    if (entry.scanDepth != null) 'scanDepth': entry.scanDepth,
    'excludeRecursion': entry.excludeRecursion,
    'preventRecursion': entry.preventRecursion,
    'delayUntilRecursion': entry.delayUntilRecursion,
    'sticky': entry.sticky,
    'cooldown': entry.cooldown,
    'delay': entry.delay,
    'ignoreBudget': entry.ignoreBudget,
    'group': entry.group,
    'groupOverride': entry.groupOverride,
    'groupWeight': entry.groupWeight,
  };
}

Map<String, Object?> _regexRule(RegexRule rule) => {
  'scriptName': rule.name,
  'findRegex': rule.pattern,
  'replaceString': rule.replacement,
  'trimStrings': rule.trimStrings,
  'placement': [
    for (final placement in rule.placements)
      switch (placement) {
        RegexPlacement.userInput => 1,
        RegexPlacement.aiOutput => 2,
        RegexPlacement.worldInfo => 5,
      },
  ],
  'markdownOnly':
      rule.scope == RegexScope.display ||
      rule.scope == RegexScope.displayAndPrompt,
  'promptOnly':
      rule.scope == RegexScope.prompt ||
      rule.scope == RegexScope.displayAndPrompt,
  'disabled': !rule.enabled,
  'runOnEdit': rule.runOnEdit,
  'substituteRegex': switch (rule.macroMode) {
    RegexMacroMode.none => 0,
    RegexMacroMode.raw => 1,
    RegexMacroMode.escaped => 2,
  },
  'minDepth': rule.minDepth,
  'maxDepth': rule.maxDepth,
};

final class StResourceExportTooLarge implements Exception {
  const StResourceExportTooLarge();
}
