// 严格读写 v10 世界书双存格式，并只读兼容 v1–v9 的旧投影与时序字段。
import 'package:nyx/domain/models/prompt_role.dart';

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

  static Worldbook decode(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'name',
      'revision',
      'entries',
      'source',
    });
    return Worldbook(
      id: jsonString(map, 'id'),
      name: jsonString(map, 'name'),
      revision: jsonInt(map, 'revision'),
      source: WorldbookCompatibilityMapper.decodeSource(map['source']),
      entries: jsonList(map, 'entries').map(_entry).toList(),
    );
  }

  /// 读取原生卡内嵌世界书：完整兼容持久化格式，并允许省略 `source`、`compatibility`
  /// 及可选高级字段，缺失项按 [WorldbookEntry] 构造器默认值补齐。
  static Worldbook decodeEmbedded(Object? value) {
    if (value is! Map<String, dynamic> ||
        !value.keys.every(const {'id', 'name', 'revision', 'source', 'entries'}.contains)) {
      throw const FormatException();
    }
    final rawEntries = jsonList(value, 'entries');
    return Worldbook(
      id: jsonString(value, 'id'),
      name: jsonString(value, 'name'),
      revision: jsonInt(value, 'revision'),
      source: value.containsKey('source')
          ? WorldbookCompatibilityMapper.decodeSource(value['source'])
          : null,
      entries: [
        for (var index = 0; index < rawEntries.length; index++)
          _embeddedEntry(rawEntries[index], index),
      ],
    );
  }

  static const _embeddedEntryKeys = {
    'id',
    'compatibility',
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
    'sticky',
    'cooldown',
    'delay',
    'ignoreBudget',
    'group',
    'groupOverride',
    'groupWeight',
  };

  static WorldbookEntry _embeddedEntry(Object? value, int index) {
    if (value is! Map<String, dynamic> ||
        !value.keys.every(_embeddedEntryKeys.contains)) {
      throw const FormatException();
    }
    final rawId = value.containsKey('id') ? jsonString(value, 'id') : '';
    return WorldbookEntry(
      id: rawId.isEmpty ? 'entry-$index' : rawId,
      compatibility: value['compatibility'] == null
          ? const WorldbookEntryCompatibility.none()
          : WorldbookCompatibilityMapper.decode(value['compatibility']),
      name: value.containsKey('name') ? jsonString(value, 'name') : '',
      keys: value.containsKey('keys') ? jsonStrings(value, 'keys') : const [],
      secondaryKeys: value.containsKey('secondaryKeys')
          ? jsonStrings(value, 'secondaryKeys')
          : const [],
      logic: value.containsKey('logic')
          ? jsonEnum(WorldbookKeyLogic.values, value, 'logic')
          : WorldbookKeyLogic.andAny,
      content: value.containsKey('content') ? jsonString(value, 'content') : '',
      constant: value.containsKey('constant')
          ? jsonBool(value, 'constant')
          : false,
      enabled: value.containsKey('enabled') ? jsonBool(value, 'enabled') : true,
      order: value.containsKey('order')
          ? jsonInt(value, 'order')
          : WorldbookEntry.defaultOrder,
      position: value.containsKey('position')
          ? jsonEnum(WorldbookPosition.values, value, 'position')
          : WorldbookPosition.beforeCharacter,
      depth: value.containsKey('depth')
          ? jsonInt(value, 'depth')
          : WorldbookEntry.defaultDepth,
      role: value.containsKey('role')
          ? jsonEnum(PromptRole.values, value, 'role')
          : PromptRole.system,
      probability: value.containsKey('probability')
          ? jsonInt(value, 'probability')
          : 100,
      caseSensitive: value.containsKey('caseSensitive')
          ? jsonOptional<bool>(value, 'caseSensitive')
          : null,
      matchWholeWords: value.containsKey('matchWholeWords')
          ? jsonOptional<bool>(value, 'matchWholeWords')
          : null,
      scanDepth: value.containsKey('scanDepth')
          ? jsonOptional<int>(value, 'scanDepth')
          : null,
      excludeRecursion: value.containsKey('excludeRecursion')
          ? jsonBool(value, 'excludeRecursion')
          : false,
      preventRecursion: value.containsKey('preventRecursion')
          ? jsonBool(value, 'preventRecursion')
          : false,
      delayUntilRecursion: value.containsKey('delayUntilRecursion')
          ? jsonBool(value, 'delayUntilRecursion')
          : false,
      sticky: value.containsKey('sticky')
          ? jsonOptional<int>(value, 'sticky')
          : null,
      cooldown: value.containsKey('cooldown')
          ? jsonOptional<int>(value, 'cooldown')
          : null,
      delay: value.containsKey('delay')
          ? jsonOptional<int>(value, 'delay')
          : null,
      ignoreBudget: value.containsKey('ignoreBudget')
          ? jsonBool(value, 'ignoreBudget')
          : false,
      group: value.containsKey('group') ? jsonString(value, 'group') : '',
      groupOverride: value.containsKey('groupOverride')
          ? jsonBool(value, 'groupOverride')
          : false,
      groupWeight: value.containsKey('groupWeight')
          ? jsonInt(value, 'groupWeight')
          : WorldbookEntry.defaultGroupWeight,
    );
  }

  static WorldbookEntry _entry(Object? value) {
    final map = jsonObject(value, const {
      'id',
      'compatibility',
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
      'sticky',
      'cooldown',
      'delay',
      'ignoreBudget',
      'group',
      'groupOverride',
      'groupWeight',
    });
    return WorldbookEntry(
      id: jsonString(map, 'id'),
      compatibility: WorldbookCompatibilityMapper.decode(map['compatibility']),
      name: jsonString(map, 'name'),
      keys: jsonStrings(map, 'keys'),
      secondaryKeys: jsonStrings(map, 'secondaryKeys'),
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
}
