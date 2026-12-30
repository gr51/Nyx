// 严格映射正则规则、完整目标与来源元数据，并兼容旧版定长匹配式和目录字段。
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/regex_script_source.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'bounded_resource_json.dart';
import 'catalog_json.dart';
import 'regex_script_source_codec.dart';

abstract final class RegexRuleMapper {
  static Map<String, Object?> encode(RegexRule rule) {
    final source = rule.scriptSource;
    validateSource(source);
    return {
      'id': rule.id,
      'name': rule.name,
      'revision': rule.revision,
      'pattern': rule.pattern,
      'replacement': rule.replacement,
      'trim': rule.trimStrings,
      'placements': [for (final placement in rule.placements) placement.name],
      'scriptPlacements': [
        for (final placement in rule.scriptPlacements) placement.name,
      ],
      'scriptType': rule.scriptType.name,
      'scriptSource': source == null
          ? null
          : {
              'document': source.document,
              'fallbackName': source.fallbackName,
            },
      'scope': rule.scope.name,
      'enabled': rule.enabled,
      'runOnEdit': rule.runOnEdit,
      'literalReplacement': rule.literalReplacement,
      'macros': rule.macroMode.name,
      'minDepth': rule.minDepth,
      'maxDepth': rule.maxDepth,
    };
  }

  static const _keys = {
    'id',
    'name',
    'revision',
    'pattern',
    'replacement',
    'trim',
    'placements',
    'scope',
    'enabled',
    'runOnEdit',
    'literalReplacement',
    'macros',
    'minDepth',
    'maxDepth',
    'scriptPlacements',
    'scriptType',
    'scriptSource',
  };

  static RegexRule decode(Object? value) {
    final map = jsonObject(value, _keys);
    final placements = [
      for (final name in jsonStrings(
        map,
        'scriptPlacements',
        max: RegexScriptPlacement.values.length,
      ))
        RegexScriptPlacement.values.firstWhere(
          (placement) => placement.name == name,
          orElse: () => throw const FormatException(),
        ),
    ];
    final projection = [
      for (final placement in placements) placement.executionPlacement.name,
    ];
    final stored = jsonStrings(
      map,
      'placements',
      max: RegexPlacement.values.length,
    );
    // Earlier catalogs kept 3/6 in scriptPlacements but omitted them from
    // placements. Accept only that exact legacy projection, not arbitrary
    // mismatches; scriptPlacements remains the source of runtime targets.
    final legacyProjection = [
      for (final placement in placements)
        if (placement != RegexScriptPlacement.slashCommand &&
            placement != RegexScriptPlacement.reasoning)
          placement.executionPlacement.name,
    ];
    bool matches(List<String> expected) =>
        stored.length == expected.length &&
        Iterable<int>.generate(stored.length).every(
          (index) => stored[index] == expected[index],
        );
    if (!matches(projection) && !matches(legacyProjection)) {
      throw const FormatException();
    }
    final rawSource = map['scriptSource'];
    RegexScriptSource? source;
    if (rawSource != null) {
      final raw = jsonObject(rawSource, {'document', 'fallbackName'});
      source = RegexScriptSource(
        document: jsonString(raw, 'document'),
        fallbackName: jsonString(raw, 'fallbackName'),
      );
      validateSource(source);
    }
    return RegexRule(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      pattern: jsonString(map, 'pattern'),
      replacement: jsonString(map, 'replacement'),
      trimStrings: jsonStrings(map, 'trim'),
      scriptPlacements: placements,
      scriptType: jsonEnum(RegexScriptType.values, map, 'scriptType'),
      scriptSource: source,
      scope: jsonEnum(RegexScope.values, map, 'scope'),
      enabled: jsonBool(map, 'enabled'),
      runOnEdit: jsonBool(map, 'runOnEdit'),
      literalReplacement: jsonBool(map, 'literalReplacement'),
      macroMode: jsonEnum(RegexMacroMode.values, map, 'macros'),
      minDepth: jsonOptional<int>(map, 'minDepth'),
      maxDepth: jsonOptional<int>(map, 'maxDepth'),
    );
  }

  static void validateSource(RegexScriptSource? source) {
    if (source == null) {
      return;
    }
    try {
      readRegexScriptSource(source);
    } on ResourceJsonLimit {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    } on FormatException {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
  }
}
