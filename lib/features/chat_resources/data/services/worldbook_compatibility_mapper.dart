// 严格读写世界书 v10 兼容元数据，并检查嵌入原始文档的有界结构。
import '../../domain/models/worldbook_compatibility.dart';
import 'catalog_json.dart';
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
    return WorldbookSource(document: document,
        projectedName: jsonString(map, 'projectedName'));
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
    'characterFilter': value.characterFilter,
    'generationTypeFilter': value.generationTypeFilter,
    'triggers': value.triggers,
    'outletName': value.outletName,
  };

  static WorldbookEntryCompatibility decode(Object? value) {
    final map = jsonObject(value, {
      'document', 'sourceKey', 'position', 'recursionDelayLevel',
      'useProbability', 'matchSources', 'automationId', 'vectorized',
      'useGroupScoring', 'characterFilter', 'generationTypeFilter',
      'triggers', 'outletName',
    });
    final document = jsonOptional<String>(map, 'document');
    if (document != null) {
      readWorldbookDocument(document);
    }
    final sources = jsonStrings(map, 'matchSources', max: WorldbookMatchSource.values.length);
    if (sources.toSet().length != sources.length ||
        sources.any((name) => !WorldbookMatchSource.values.any((s) => s.name == name))) {
      throw const FormatException();
    }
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
      characterFilter: jsonBool(map, 'characterFilter'),
      generationTypeFilter: jsonBool(map, 'generationTypeFilter'),
      triggers: jsonStrings(map, 'triggers', max: 64),
      outletName: jsonString(map, 'outletName'),
    );
  }
}
