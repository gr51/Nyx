// 严格读写世界书兼容元数据与有界原文，并从原文恢复旧版角色筛选和插槽名。
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/models/worldbook_compatibility.dart';
import 'catalog_json.dart';
import 'st_worldbook_importer.dart'
    show projectStWorldbookEntry, stWorldbookGenerationFilter;
import 'worldbook_json.dart';

abstract final class WorldbookCompatibilityMapper {
  static Map<String, Object?>? encodeSource(WorldbookSource? source) =>
      source == null ? null : {
        'document': source.document,
        'projectedName': source.projectedName,
      };

  static WorldbookSource? decodeSource(Object? value) {
    if (value == null) {
      return null;
    }
    final map = jsonObject(value, {'document', 'projectedName'});
    final document = jsonString(map, 'document');
    final root = readWorldbookDocument(document);
    final book = stWorldbookIn(root);
    if (book == null || (book['entries'] is! List && book['entries'] is! Map)) {
      throw const FormatException();
    }
    return WorldbookSource(
      document: document,
      projectedName: jsonString(map, 'projectedName'),
      bookSettings: worldbookBookSettingsFromBook(book),
    );
  }

  static Map<String, Object?> encode(WorldbookEntryCompatibility value) => {
    'document': value.document,
    'sourceKey': value.sourceKey,
    'position': value.position?.name,
    'recursionDelayLevel': value.recursionDelayLevel,
    'useProbability': value.useProbability,
    'matchSources': [
      for (final source in WorldbookMatchSource.values)
        if (value.matchSources.contains(source)) source.name,
    ],
    'automationId': value.automationId,
    'vectorized': value.vectorized,
    'useGroupScoring': value.useGroupScoring,
    'characterFilter': value.characterFilterRule == null
        ? (value.characterFilter ? true : null)
        : encodeWorldbookCharacterFilter(value.characterFilterRule),
    'generationTypeFilter': value.generationTypeFilter,
    'triggers': value.triggers,
    'outletName': value.outletName,
    'outletNameExact': true,
  };

  static WorldbookEntryCompatibility decode(Object? value) {
    final exactOutlet = value is Map<String, dynamic> && value.containsKey('outletNameExact');
    final map = jsonObject(value, {
      'document', 'sourceKey', 'position', 'recursionDelayLevel',
      'useProbability', 'matchSources', 'automationId', 'vectorized',
      'useGroupScoring', 'characterFilter', 'generationTypeFilter',
      'triggers', 'outletName',
      if (exactOutlet) 'outletNameExact',
    });
    if (exactOutlet && !jsonBool(map, 'outletNameExact')) {
      throw const FormatException();
    }
    final document = jsonOptional<String>(map, 'document');
    final raw = document == null ? null : readWorldbookDocument(document);
    final character = _decodeCharacterFilter(map['characterFilter'], raw);
    var outletName = jsonString(map, 'outletName');
    if (!exactOutlet && raw != null) {
      // Older v10 normalized identifiers while outlet execution was disabled.
      // Recover only the untouched projection, never an explicitly edited name.
      final wrapper = raw['extensions'];
      final fromCard = !raw.containsKey('key');
      final outletField = fromCard ? 'outlet_name' : 'outletName';
      final original = raw['outletName'] ??
          (wrapper is Map<String, dynamic>
              ? wrapper[outletField] ?? wrapper['outlet_name'] ?? wrapper['outletName']
              : null);
      final oldProjection = projectStWorldbookEntry(raw, 'migration').compatibility.outletName;
      if (outletName == oldProjection) {
        outletName = original is String ? original : '';
      }
    }
    final sources = jsonStrings(map, 'matchSources', max: WorldbookMatchSource.values.length);
    if (sources.toSet().length != sources.length ||
        sources.any((name) => !WorldbookMatchSource.values.any((s) => s.name == name))) {
      throw const FormatException();
    }
    final storedRestriction = jsonBool(map, 'generationTypeFilter');
    final storedTriggers = jsonStrings(map, 'triggers', max: 64);
    // 旧版本可能把非列表的条件记为无限制；原字段仍在归档里。
    final generation = raw == null
        ? (restricted: storedRestriction, names: storedTriggers)
        : stWorldbookGenerationFilter(raw);
    return WorldbookEntryCompatibility(
      document: document,
      sourceKey: jsonOptional<String>(map, 'sourceKey'),
      position: map['position'] == null ? null
          : jsonEnum(WorldbookExternalPosition.values, map, 'position'),
      recursionDelayLevel: jsonOptional<num>(map, 'recursionDelayLevel'),
      useProbability: jsonBool(map, 'useProbability'),
      matchSources: {
        for (final source in WorldbookMatchSource.values)
          if (sources.contains(source.name)) source,
      },
      automationId: jsonString(map, 'automationId'),
      vectorized: jsonBool(map, 'vectorized'),
      useGroupScoring: jsonBool(map, 'useGroupScoring'),
      characterFilter: character.blocked,
      characterFilterRule: character.rule,
      generationTypeFilter: generation.restricted,
      triggers: generation.names,
      outletName: outletName,
    );
  }

  static ({bool blocked, WorldbookCharacterFilter? rule}) _decodeCharacterFilter(
    Object? stored,
    Map<String, dynamic>? raw,
  ) {
    if (stored is bool) {
      // 旧版只存是否有筛选；能从归档恢复完整规则时才解除阻断。
      final original = raw == null ? null : stWorldbookCharacterFilter(raw);
      final rule = original?.rule;
      return (
        blocked: rule == null && (stored || (original?.blocked ?? false)),
        rule: rule,
      );
    }
    // 新版 null 是无筛选（也可能是用户显式清除），不再回读旧原文。
    if (stored == null) return (blocked: false, rule: null);
    final rule = decodeWorldbookCharacterFilter(stored);
    if (rule == null || !rule.hasSelectors) throw const FormatException();
    return (blocked: false, rule: rule);
  }
}
