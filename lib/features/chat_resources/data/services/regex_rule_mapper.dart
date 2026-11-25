// 在目录 JSON 与正则规则之间转换，并把旧版的定长匹配式读成等效的正则。
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'catalog_json.dart';

abstract final class RegexRuleMapper {
  static Map<String, Object?> encode(RegexRule rule) => {
    'id': rule.id,
    'name': rule.name,
    'revision': rule.revision,
    'pattern': rule.pattern,
    'replacement': rule.replacement,
    'trim': rule.trimStrings,
    'placements': [for (final placement in rule.placements) placement.name],
    'scope': rule.scope.name,
    'enabled': rule.enabled,
    'runOnEdit': rule.runOnEdit,
    'literalReplacement': rule.literalReplacement,
    'macros': rule.macroMode.name,
    'minDepth': rule.minDepth,
    'maxDepth': rule.maxDepth,
  };

  /// Version 5 did not store literal replacement mode.
  static RegexRule decodeV5(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.containsKey('literalReplacement')) {
      throw const FormatException();
    }
    return decode({...value, 'literalReplacement': false});
  }

  static RegexRule decode(Object? value) {
    final map = jsonObject(value, const {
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
    });
    return RegexRule(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      pattern: jsonString(map, 'pattern'),
      replacement: jsonString(map, 'replacement'),
      trimStrings: jsonStrings(
        map,
        'trim',
        max: ResourceCatalogLimits.trimStrings,
      ),
      placements: [
        for (final name in jsonStrings(
          map,
          'placements',
          max: RegexPlacement.values.length,
        ))
          RegexPlacement.values.firstWhere(
            (placement) => placement.name == name,
            orElse: () => throw const FormatException(),
          ),
      ],
      scope: jsonEnum(RegexScope.values, map, 'scope'),
      enabled: jsonBool(map, 'enabled'),
      runOnEdit: jsonBool(map, 'runOnEdit'),
      literalReplacement: jsonBool(map, 'literalReplacement'),
      macroMode: jsonEnum(RegexMacroMode.values, map, 'macros'),
      minDepth: jsonOptional<int>(map, 'minDepth'),
      maxDepth: jsonOptional<int>(map, 'maxDepth'),
    );
  }

  /// Reads a rule stored when patterns were fixed-width and only ever
  /// rewrote the user's messages on their way out. Every pattern of that
  /// language means the same as an expression, given that it replaced every
  /// match and its dot took line breaks too.
  static RegexRule decodeLegacy(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'name',
      'revision',
      'pattern',
      'replacement',
      'enabled',
      'order',
    });
    jsonInt(map, 'order');
    return RegexRule(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      pattern: '/${jsonString(map, 'pattern')}/gs',
      replacement: jsonString(map, 'replacement'),
      literalReplacement: true,
      placements: const [RegexPlacement.userInput],
      scope: RegexScope.prompt,
      enabled: jsonBool(map, 'enabled'),
    );
  }
}
