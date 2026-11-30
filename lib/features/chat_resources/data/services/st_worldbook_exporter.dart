// 在原始 ST 文档上只回写编辑过的世界书投影，保留包装、未知键和外部表示。
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_compatibility.dart';
import '../../domain/models/worldbook_entry.dart';
import 'st_worldbook_importer.dart';
import 'worldbook_json.dart';

Map<String, dynamic> exportStWorldbookDocument(Worldbook book) {
  final source = book.source;
  final root = source == null
      ? <String, dynamic>{'name': book.name, 'entries': <String, dynamic>{}}
      : readWorldbookDocument(source.document);
  final target = stWorldbookIn(root);
  if (target == null) {
    throw ArgumentError('Invalid worldbook source <redacted>');
  }
  if (source == null || source.projectedName != book.name) {
    target['name'] = book.name;
  }
  final original = target['entries'];
  final array = original is List;
  final old = switch (original) {
    final Map<String, dynamic> map => map,
    final List list => <String, dynamic>{
      for (final (index, item) in list.indexed) '$index': item,
    },
    _ => throw ArgumentError('Invalid worldbook entries <redacted>'),
  };
  final entries = <String, dynamic>{};
  final reserved = {...old.keys};
  final used = <String>{};
  var next = 0;
  String fresh() {
    while (reserved.contains('$next')) {
      next++;
    }
    final key = '${next++}';
    reserved.add(key);
    return key;
  }
  for (final entry in book.entries) {
    final key = entry.compatibility.sourceKey;
    final retained = key != null && old[key] is Map && used.add(key);
    final outputKey = retained ? key : fresh();
    entries[outputKey] = _entry(entry, int.tryParse(outputKey) ?? next++,
        card: array, newIdentity: !retained);
  }
  // Preserve non-object slots and their order on an unmodified document.
  final complete = <String, dynamic>{};
  final retainedOrder = old.keys.where(entries.containsKey).toList();
  final currentOrder = entries.keys.where(old.containsKey).toList();
  final sameOrder = retainedOrder.length == currentOrder.length &&
      retainedOrder.indexed.every((pair) => pair.$2 == currentOrder[pair.$1]);
  if (sameOrder) {
    for (final item in old.entries) {
      if (entries.containsKey(item.key)) {
        complete[item.key] = entries.remove(item.key);
      } else if (item.value is! Map<String, dynamic>) {
        complete[item.key] = item.value;
      }
    }
    complete.addAll(entries);
  } else {
    complete.addAll(entries);
    for (final item in old.entries) {
      if (item.value is! Map<String, dynamic>) {
        complete[item.key] = item.value;
      }
    }
  }
  target['entries'] = array ? complete.values.toList() : complete;
  return root;
}


/// 生成酒馆世界书更新事件使用的独立条目，避免附带原始导入文档。
Map<String, Object?> projectStWorldInfoEntry(
  WorldbookEntry entry, {
  required int uid,
  required int displayIndex,
}) => {
  ..._fields(entry),
  'uid': uid,
  'displayIndex': displayIndex,
  'disable': !entry.enabled,
  'position': _positionCode(entry),
};

Map<String, dynamic> _entry(WorldbookEntry entry, int uid, {
  required bool card,
  required bool newIdentity,
}) {
  final document = entry.compatibility.document;
  final raw = document == null ? <String, dynamic>{} : readWorldbookDocument(document);
  final original = document == null ? null : projectStWorldbookEntry(raw, entry.id);
  final current = _fields(entry);
  final before = original == null ? null : _fields(original);
  final extensions = raw['extensions'] is Map<String, dynamic>
      ? raw['extensions'] as Map<String, dynamic> : <String, dynamic>{};
  for (final field in current.entries) {
    if (before != null && _same(field.value, before[field.key])) {
      continue;
    }
    _writeField(raw, extensions, field.key, field.value, card: card);
  }
  final compatibility = entry.compatibility;
  final rule = compatibility.characterFilterRule;
  if (compatibility.characterFilter) {
    if (original?.compatibility.characterFilter != true) {
      // 只有本地旧布尔标记时，导出后再导入也不能把它误认成无限制。
      _writeCharacterFilter(raw, true, card: card);
    }
  } else if (rule != original?.compatibility.characterFilterRule) {
    // 用空筛选覆盖旧值，避免清空主字段后使归档中的兼容别名重新生效。
    _writeCharacterFilter(raw, encodeWorldbookCharacterFilter(rule), card: card);
  }
  if (original == null || entry.enabled != original.enabled) {
    if (card) {
      raw['enabled'] = entry.enabled;
      raw.remove('disable');
    } else {
      raw['disable'] = !entry.enabled;
      raw.remove('enabled');
    }
  }
  if (original == null || entry.position != original.position ||
      entry.compatibility.position != original.compatibility.position) {
    _writePosition(raw, extensions, _positionCode(entry), card: card);
  }
  if (card) {
    if (newIdentity) {
      raw['id'] = uid;
    }
  } else if (newIdentity) {
    raw['uid'] = uid;
  }
  return raw;
}

void _writeCharacterFilter(
  Map<String, dynamic> raw,
  Object value, {
  required bool card,
}) {
  final fields = stWorldbookCharacterFilterFields(raw).toList();
  for (final field in fields) {
    if (field.object[field.key] != null) {
      field.object[field.key] = value;
      return;
    }
  }
  final field = fields.firstOrNull;
  if (field != null) {
    field.object[field.key] = value;
  } else {
    raw[card ? 'character_filter' : 'characterFilter'] = value;
  }
}

void _writeField(
  Map<String, dynamic> raw,
  Map<String, dynamic> extensions,
  String field,
  Object? value, {
  required bool card,
}) {
  final cardField = _cardFields[field];
  if (cardField != null) {
    final String key;
    if (raw[field] != null) {
      key = field;
    } else if (raw[cardField] != null || card) {
      key = cardField;
    } else {
      key = field;
    }
    raw[key] = value;
    return;
  }
  final extensionField = _extensionFields[field] ?? field;
  if (raw[field] != null) {
    raw[field] = value;
    // Clearing the effective value must also clear a non-null fallback.
    if (value == null && extensions[extensionField] != null) {
      extensions[extensionField] = null;
    }
  } else if (extensions[extensionField] != null ||
      (card && (!raw.containsKey('extensions') ||
          raw['extensions'] is Map<String, dynamic>))) {
    extensions[extensionField] = value;
    raw['extensions'] = extensions;
  } else {
    raw[field] = value;
  }
}

void _writePosition(
  Map<String, dynamic> raw,
  Map<String, dynamic> extensions,
  int position, {
  required bool card,
}) {
  final named = raw['position'];
  if (named is num) {
    raw['position'] = position;
  } else if (extensions['position'] != null) {
    extensions['position'] = position;
    raw['extensions'] = extensions;
  } else if ((named == 'before_char' || named == 'after_char') &&
      (position == 0 || position == 1)) {
    raw['position'] = position == 0 ? 'before_char' : 'after_char';
  } else if (card && (!raw.containsKey('extensions') ||
      raw['extensions'] is Map<String, dynamic>)) {
    // Keep an existing named representation while the numeric extension wins.
    if (named == null) {
      raw['position'] = position == 0 ? 'before_char' : 'after_char';
    }
    extensions['position'] = position;
    raw['extensions'] = extensions;
  } else {
    raw['position'] = position;
  }
}

int _positionCode(WorldbookEntry entry) => switch (entry.compatibility.position) {
  WorldbookExternalPosition.beforeAuthorNote => 2,
  WorldbookExternalPosition.afterAuthorNote => 3,
  WorldbookExternalPosition.outlet => 7,
  WorldbookExternalPosition.unknown => -1,
  null => switch (entry.position) {
    WorldbookPosition.beforeCharacter => 0,
    WorldbookPosition.afterCharacter => 1,
    WorldbookPosition.atDepth => 4,
    WorldbookPosition.examplesTop => 5,
    WorldbookPosition.examplesBottom => 6,
  },
};

bool _same(Object? a, Object? b) => a is List && b is List
    ? a.length == b.length && a.indexed.every((pair) => pair.$2 == b[pair.$1])
    : a == b;

Map<String, Object?> _fields(WorldbookEntry entry) {
  final compatibility = entry.compatibility;
  return {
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
    'depth': entry.depth,
    'role': switch (entry.role) {
      PromptRole.system => 0,
      PromptRole.user => 1,
      PromptRole.assistant => 2,
    },
    'useProbability': compatibility.useProbability,
    'probability': entry.probability,
    'caseSensitive': entry.caseSensitive,
    'matchWholeWords': entry.matchWholeWords,
    'scanDepth': entry.scanDepth,
    'excludeRecursion': entry.excludeRecursion,
    'preventRecursion': entry.preventRecursion,
    'delayUntilRecursion': entry.delayUntilRecursion
        ? compatibility.recursionDelayLevel ?? true : false,
    'sticky': entry.sticky,
    'cooldown': entry.cooldown,
    'delay': entry.delay,
    'ignoreBudget': entry.ignoreBudget,
    'group': entry.group,
    'groupOverride': entry.groupOverride,
    'groupWeight': entry.groupWeight,
    'automationId': compatibility.automationId,
    'vectorized': compatibility.vectorized,
    'useGroupScoring': compatibility.useGroupScoring,
    'outletName': compatibility.outletName,
    'triggers': compatibility.triggers,
    for (final source in WorldbookMatchSource.values)
      stMatchFields[source]!.$1: compatibility.matchSources.contains(source),
  };
}

const _cardFields = {
  'key': 'keys', 'keysecondary': 'secondary_keys', 'comment': 'name',
  'content': 'content', 'constant': 'constant', 'selective': 'selective',
  'order': 'insertion_order',
};
const _extensionFields = {
  'depth': 'depth', 'role': 'role', 'probability': 'probability',
  'useProbability': 'useProbability', 'selectiveLogic': 'selectiveLogic',
  'group': 'group', 'vectorized': 'vectorized', 'triggers': 'triggers',
  'excludeRecursion': 'exclude_recursion', 'preventRecursion': 'prevent_recursion',
  'delayUntilRecursion': 'delay_until_recursion', 'ignoreBudget': 'ignore_budget',
  'groupOverride': 'group_override', 'groupWeight': 'group_weight',
  'scanDepth': 'scan_depth', 'caseSensitive': 'case_sensitive',
  'matchWholeWords': 'match_whole_words', 'automationId': 'automation_id',
  'useGroupScoring': 'use_group_scoring', 'outletName': 'outlet_name',
  'matchCharacterDescription': 'match_character_description',
  'matchCharacterPersonality': 'match_character_personality',
  'matchCharacterDepthPrompt': 'match_character_depth_prompt',
  'matchScenario': 'match_scenario', 'matchCreatorNotes': 'match_creator_notes',
  'matchPersonaDescription': 'match_persona_description',
};
