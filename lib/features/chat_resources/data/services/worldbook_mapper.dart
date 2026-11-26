// 严格读写 v10 世界书双存格式，并只读兼容 v1–v9 的旧投影与时序字段。
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_compatibility.dart';
import '../../domain/models/worldbook_entry.dart';
import 'catalog_json.dart';
import 'worldbook_compatibility_mapper.dart';

abstract final class WorldbookMapper {
  static Map<String, Object?> encode(Worldbook book) => {
    'id': book.id,
    'name': book.name,
    'revision': book.revision,
    'source': WorldbookCompatibilityMapper.encodeSource(book.source),
    'entries': [
      for (final entry in book.entries)
        {
          'id': entry.id,
          'compatibility': WorldbookCompatibilityMapper.encode(entry.compatibility),
          'name': entry.name,
          'keys': entry.keys,
          'secondaryKeys': entry.secondaryKeys,
          'logic': entry.logic.name,
          'content': entry.content,
          'constant': entry.constant,
          'enabled': entry.enabled,
          'order': entry.order,
          'position': entry.position.name,
          'depth': entry.depth,
          'role': entry.role.name,
          'probability': entry.probability,
          'caseSensitive': entry.caseSensitive,
          'matchWholeWords': entry.matchWholeWords,
          'scanDepth': entry.scanDepth,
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
        },
    ],
  };

  static Worldbook decode(Object? value) =>
      _book(value, (entry) => _entry(entry, 10), version: 10);

  /// Catalog v4–v6 has the full entry projection without timing fields.
  static Worldbook decodeV6(Object? value) =>
      _book(value, (entry) => _entry(entry, 6));

  /// Catalog v7–v9 has timing fields, but no source or compatibility keys.
  static Worldbook decodeV9(Object? value) =>
      _book(value, (entry) => _entry(entry, 9));

  static Worldbook decodeVersion(Object? value, int version) => switch (version) {
    >= 1 && < 4 => decodeLegacy(value),
    >= 4 && < 7 => decodeV6(value),
    >= 7 && < 10 => decodeV9(value),
    10 => decode(value),
    _ => throw const FormatException(),
  };

  /// Reads a worldbook stored before entries had more than keys and text.
  static Worldbook decodeLegacy(Object? value) => _book(value, _legacyEntry);

  static Worldbook _book(
    Object? value,
    WorldbookEntry Function(Object? value) entry, {
    int version = 1,
  }) {
    final map = jsonObject(value, {
      'id', 'name', 'revision', 'entries',
      if (version >= 10) 'source',
    });
    return Worldbook(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      source: version >= 10
          ? WorldbookCompatibilityMapper.decodeSource(map['source'])
          : null,
      entries: jsonList(
        map,
        'entries',
        max: ResourceCatalogLimits.entries,
      ).map(entry).toList(),
    );
  }

  static WorldbookEntry _entry(Object? value, int version) {
    final map = jsonObject(value, {
      'id',
      if (version >= 10) 'compatibility',
      'name',
      'keys',
      'secondaryKeys',
      'logic',
      'content',
      'constant',
      'enabled',
      'order',
      'position',
      'depth',
      'role',
      'probability',
      'caseSensitive',
      'matchWholeWords',
      'scanDepth',
      'excludeRecursion',
      'preventRecursion',
      'delayUntilRecursion',
      if (version >= 7) ...{'sticky', 'cooldown', 'delay'},
      'ignoreBudget',
      'group',
      'groupOverride',
      'groupWeight',
    });
    return WorldbookEntry(
      id: jsonString(map, 'id'),
      compatibility: version >= 10
          ? WorldbookCompatibilityMapper.decode(map['compatibility'])
          : const WorldbookEntryCompatibility.none(),
      name: jsonString(map, 'name'),
      keys: jsonStrings(map, 'keys', max: ResourceCatalogLimits.keys),
      secondaryKeys: jsonStrings(
        map,
        'secondaryKeys',
        max: ResourceCatalogLimits.keys,
      ),
      logic: jsonEnum(WorldbookKeyLogic.values, map, 'logic'),
      content: jsonString(map, 'content'),
      constant: jsonBool(map, 'constant'),
      enabled: jsonBool(map, 'enabled'),
      order: jsonInt(map, 'order'),
      position: jsonEnum(WorldbookPosition.values, map, 'position'),
      depth: jsonInt(map, 'depth'),
      role: jsonEnum(PromptRole.values, map, 'role'),
      probability: jsonInt(map, 'probability'),
      caseSensitive: jsonOptional<bool>(map, 'caseSensitive'),
      matchWholeWords: jsonOptional<bool>(map, 'matchWholeWords'),
      scanDepth: jsonOptional<int>(map, 'scanDepth'),
      excludeRecursion: jsonBool(map, 'excludeRecursion'),
      preventRecursion: jsonBool(map, 'preventRecursion'),
      delayUntilRecursion: jsonBool(map, 'delayUntilRecursion'),
      sticky: jsonOptional<int>(map, 'sticky'),
      cooldown: jsonOptional<int>(map, 'cooldown'),
      delay: jsonOptional<int>(map, 'delay'),
      ignoreBudget: jsonBool(map, 'ignoreBudget'),
      group: jsonString(map, 'group'),
      groupOverride: jsonBool(map, 'groupOverride'),
      groupWeight: jsonInt(map, 'groupWeight'),
    );
  }

  static WorldbookEntry _legacyEntry(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'keys',
      'content',
      'constant',
      'enabled',
    });
    return WorldbookEntry(
      id: jsonString(map, 'id'),
      keys: jsonStrings(map, 'keys', max: 16),
      content: jsonString(map, 'content'),
      constant: jsonBool(map, 'constant'),
      enabled: jsonBool(map, 'enabled'),
    );
  }
}
