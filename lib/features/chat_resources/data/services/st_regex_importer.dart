// 将有界正则脚本投影为可执行规则，并完整保存来源以保留未知字段与不可执行 placement。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/regex_script_source.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/services/regex_pattern.dart';
import 'bounded_resource_json.dart';
import 'import_json.dart';
import 'regex_script_source_codec.dart';

/// Its long retired way of saying "only what is shown".
const _displayPlacement = 0;

/// Reads one exported script, or a list of them, into rules named after
/// each script or else [name]. No more than a catalog holds are returned.
///
/// A script whose pattern does not compile arrives switched off, to be
/// mended in the editor. Throws [ResourceImportException] when [bytes] hold
/// no script at all. [scriptType] supplies the type of an enclosing character
/// or preset; without it, the script's type is read, defaulting to GLOBAL.
List<RegexRule> importStRegexScripts(
  List<int> bytes, {
  required String name,
  RegexScriptType? scriptType,
  String Function() newId = newOpaqueId,
}) {
  if (bytes.length > ResourceCatalogLimits.regexImportBytes) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  final Object? root;
  try {
    root = decodeBoundedResourceJson(
      utf8.decode(bytes),
      maxDepth: ResourceCatalogLimits.regexSourceDepth + 1,
      maxItems: ResourceCatalogLimits.regexSourceItems,
    );
  } on ResourceJsonLimit {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  } on FormatException {
    throw const ResourceImportException(ResourceImportIssue.unreadable);
  }
  if (root is List &&
      root.length > ResourceCatalogLimits.resourcesPerKind) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  final rules = <RegexRule>[];
  var oversized = false;
  for (final raw in root is List ? root : [root]) {
    if (raw is! Map<String, dynamic>) {
      continue;
    }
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
        replacement.length > ResourceCatalogLimits.replacement ||
        regexTrimSourceTooLarge(raw['trimStrings'])) {
      oversized = true;
      continue;
    }
    final source = RegexScriptSource(
      document: jsonEncode(raw),
      fallbackName: importLabel(null, name),
    );
    try {
      readRegexScriptSource(source);
    } on ResourceJsonLimit {
      oversized = true;
      continue;
    }
    final macroMode = _macroMode(raw['substituteRegex']);
    final listed = raw['placement'];
    final numbers = [
      if (listed is List)
        for (final value in listed)
          if (value is int) value,
    ];
    // Keep the existing migration of the retired display-only target. Adding
    // new runtime targets must not opt an old placement-0 rule into commands
    // or reasoning that its stored projection never selected.
    final retired = numbers.contains(_displayPlacement);
    final placements = retired && numbers.length == 1
        ? const [
            RegexScriptPlacement.userInput,
            RegexScriptPlacement.aiOutput,
            RegexScriptPlacement.worldInfo,
          ]
        : {
            for (final number in numbers)
              for (final target in RegexScriptPlacement.values)
                if (target.code == number) target,
          }.toList();
    final display = retired || raw['markdownOnly'] == true;
    final prompt = retired || raw['promptOnly'] == true;
    rules.add(
      RegexRule(
        id: newId(),
        name: importLabel(raw['scriptName'], name),
        pattern: pattern,
        replacement: replacement,
        trimStrings: _trimStrings(raw['trimStrings']),
        scriptPlacements: placements,
        scriptSource: source,
        scriptType: scriptType ?? _scriptType(raw['scriptType']),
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
    if (macroMode == RegexMacroMode.none) {
      pattern.compile();
    }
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

RegexScriptType _scriptType(Object? value) => switch (value) {
  null || 0 || 'GLOBAL' => RegexScriptType.global,
  1 || 'SCOPED' => RegexScriptType.scoped,
  2 || 'PRESET' => RegexScriptType.preset,
  _ => RegexScriptType.unknown,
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
