// 把 SillyTavern 导出的正则脚本（单个或一组）读成正则规则，不支持的作用对象略去。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/services/regex_pattern.dart';
import 'import_json.dart';

/// What SillyTavern numbers the texts a script reads. Slash commands and
/// reasoning blocks have no counterpart here.
const _placements = {
  1: RegexPlacement.userInput,
  2: RegexPlacement.aiOutput,
  5: RegexPlacement.worldInfo,
};

/// Its long retired way of saying "only what is shown".
const _displayPlacement = 0;

/// Reads one exported script, or a list of them, into rules named after
/// each script or else [name]. No more than a catalog holds are returned.
///
/// A script whose pattern does not compile arrives switched off, to be
/// mended in the editor. Throws [ResourceImportException] when [bytes] hold
/// no script at all.
List<RegexRule> importStRegexScripts(
  List<int> bytes, {
  required String name,
  String Function() newId = newOpaqueId,
}) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const ResourceImportException(ResourceImportIssue.unreadable);
  }
  final rules = <RegexRule>[];
  var oversized = false;
  for (final raw in root is List ? root : [root]) {
    if (rules.length == ResourceCatalogLimits.resourcesPerKind) break;
    if (raw is! Map<String, dynamic>) continue;
    final pattern = raw['findRegex'];
    final replacement = raw['replaceString'] ?? '';
    if (pattern is! String ||
        pattern.isEmpty ||
        pattern.contains('\u0000') ||
        replacement is! String ||
        replacement.contains('\u0000')) {
      continue;
    }
    if (pattern.length > ResourceCatalogLimits.pattern ||
        replacement.length > ResourceCatalogLimits.replacement) {
      oversized = true;
      continue;
    }
    final macroMode = _macroMode(raw['substituteRegex']);
    final listed = raw['placement'];
    final numbers = [
      if (listed is List)
        for (final value in listed)
          if (value is num) value.toInt(),
    ];
    // A script of the retired kind read every text when it named no other.
    final retired = numbers.contains(_displayPlacement);
    final placements = retired && numbers.length == 1
        ? RegexPlacement.values
        : {for (final number in numbers) ?_placements[number]}.toList();
    final display = retired || raw['markdownOnly'] == true;
    final prompt = retired || raw['promptOnly'] == true;
    rules.add(
      RegexRule(
        id: newId(),
        name: importLabel(raw['scriptName'], name),
        pattern: pattern,
        replacement: replacement,
        trimStrings: _trimStrings(raw['trimStrings']),
        placements: placements,
        scope: switch ((display, prompt)) {
          (true, true) => RegexScope.displayAndPrompt,
          (true, false) => RegexScope.display,
          (false, true) => RegexScope.prompt,
          (false, false) => RegexScope.message,
        },
        // With macros in it, only the conversation can tell what it becomes.
        enabled: raw['disabled'] != true && _usablePattern(pattern, macroMode),
        runOnEdit: raw['runOnEdit'] == true,
        macroMode: macroMode,
        minDepth: _depth(raw['minDepth']),
        maxDepth: _depth(raw['maxDepth']),
      ),
    );
  }
  if (rules.isEmpty) {
    throw ResourceImportException(
      oversized
          ? ResourceImportIssue.tooLarge
          : ResourceImportIssue.unrecognized,
    );
  }
  return rules;
}

bool _usablePattern(String written, RegexMacroMode macroMode) {
  try {
    final pattern = RegexPattern.parse(written);
    if (macroMode == RegexMacroMode.none) pattern.compile();
    return true;
  } on FormatException {
    return false;
  }
}

RegexMacroMode _macroMode(Object? value) => switch (value) {
  1 || true => RegexMacroMode.raw,
  2 => RegexMacroMode.escaped,
  _ => RegexMacroMode.none,
};

List<String> _trimStrings(Object? value) => value is! List
    ? const []
    : {
        for (final trim in value)
          if (trim is String &&
              trim.isNotEmpty &&
              trim.length <= ResourceCatalogLimits.trimString &&
              !trim.contains('\u0000'))
            trim,
      }.take(ResourceCatalogLimits.trimStrings).toList();

/// A depth limit; SillyTavern writes none as null, NaN or a negative number.
int? _depth(Object? value) => value is num && value.isFinite && value >= 0
    ? importBounded(value, 0, ResourceCatalogLimits.regexDepth)
    : null;
