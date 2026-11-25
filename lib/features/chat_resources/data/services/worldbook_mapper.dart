// 在目录 JSON 与世界书之间转换，并读取只有关键词、正文与常驻开关的旧版词条。
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import 'catalog_json.dart';

abstract final class WorldbookMapper {
  static Map<String, Object?> encode(Worldbook book) => {
    'id': book.id,
    'name': book.name,
    'revision': book.revision,
    'entries': [
      for (final entry in book.entries)
        {
          'id': entry.id,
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

  static Worldbook decode(Object? value) => _book(value, _entry);

  /// Reads a worldbook stored before entries had more than keys and text.
  static Worldbook decodeLegacy(Object? value) => _book(value, _legacyEntry);

  static Worldbook _book(
    Object? value,
    WorldbookEntry Function(Object? value) entry,
  ) {
    final map = jsonObject(value, const {'id', 'name', 'revision', 'entries'});
    return Worldbook(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      entries: jsonList(
        map,
        'entries',
        max: ResourceCatalogLimits.entries,
      ).map(entry).toList(),
    );
  }

  static WorldbookEntry _entry(Object? value) {
    final map = jsonObject(value, {
      'id',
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
      if (value is Map && value.containsKey('sticky')) 'sticky',
      if (value is Map && value.containsKey('cooldown')) 'cooldown',
      if (value is Map && value.containsKey('delay')) 'delay',
      'ignoreBudget',
      'group',
      'groupOverride',
      'groupWeight',
    });
    return WorldbookEntry(
      id: jsonString(map, 'id'),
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
