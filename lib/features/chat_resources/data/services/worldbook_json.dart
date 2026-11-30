// 复用共享 JSON 检查器，独立限制世界书原始文档的字节、深度、节点和数值。
import 'dart:convert';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/worldbook_book_setting.dart';
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/models/worldbook_compatibility.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'bounded_resource_json.dart';

const worldbookSourceMaxBytes = ResourceCatalogLimits.worldbookSource;
// Includes card wrappers and nested unknown extensions; catalog stays at 8.
const worldbookSourceMaxDepth = 16;

Map<String, dynamic> readWorldbookJson(List<int> bytes) {
  if (bytes.length > worldbookSourceMaxBytes) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  final Object? value;
  try {
    value = decodeBoundedResourceJson(
      utf8.decode(bytes),
      maxDepth: worldbookSourceMaxDepth,
      maxItems: ResourceCatalogLimits.worldbookSourceNodes,
    );
  } on ResourceJsonLimit {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  } on ResourceJsonNonFinite {
    throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
  } on FormatException {
    throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
  }
  if (value is! Map<String, dynamic>) {
    throw const FormatException();
  }
  var nodes = 0;
  void check(Object? item) {
    if (++nodes > ResourceCatalogLimits.worldbookSourceNodes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    if (item is Map<String, dynamic>) {
      for (final child in item.values) {
        check(child);
      }
    } else if (item is List) {
      for (final child in item) {
        check(child);
      }
    }
  }
  check(value);
  return value;
}

Map<String, dynamic> readWorldbookDocument(String document) =>
    readWorldbookJson(utf8.encode(document));

// 独立世界书字段优先，其次是卡内词条及其扩展字段中的旧写法。
Iterable<({Map<String, dynamic> object, String key})>
stWorldbookCharacterFilterFields(Map<String, dynamic> raw) sync* {
  for (final key in const ['characterFilter', 'character_filter']) {
    if (raw.containsKey(key)) yield (object: raw, key: key);
  }
  final extensions = raw['extensions'];
  if (extensions is Map<String, dynamic>) {
    for (final key in const ['character_filter', 'characterFilter']) {
      if (extensions.containsKey(key)) yield (object: extensions, key: key);
    }
  }
}

/// 只投影能完整解释的筛选；不裁剪名单，以免改变排除范围。
({bool blocked, WorldbookCharacterFilter? rule}) stWorldbookCharacterFilter(
  Map<String, dynamic> raw,
) {
  for (final field in stWorldbookCharacterFilterFields(raw)) {
    final value = field.object[field.key];
    if (value == null) continue;
    final rule = decodeWorldbookCharacterFilter(value);
    return (blocked: rule == null, rule: rule?.hasSelectors == true ? rule : null);
  }
  return (blocked: false, rule: null);
}

WorldbookCharacterFilter? decodeWorldbookCharacterFilter(Object? value) {
  if (value is! Map<String, dynamic> || value.isEmpty ||
      value.keys.any((key) => !const {'isExclude', 'names', 'tags'}.contains(key))) {
    return null;
  }
  final isExclude = value['isExclude'];
  if (value.containsKey('isExclude') && isExclude is! bool) return null;
  List<String>? selectors(String key) {
    if (!value.containsKey(key)) return const [];
    final items = value[key];
    if (items is! List || items.length > ResourceCatalogLimits.keys ||
        items.any((item) => item is! String)) {
      return null;
    }
    final strings = items.cast<String>();
    return WorldbookCharacterFilter.validSelectors(strings) ? strings : null;
  }

  final names = selectors('names');
  final tags = selectors('tags');
  if (names == null || tags == null) return null;
  return WorldbookCharacterFilter(isExclude: isExclude == true, names: names, tags: tags);
}

Map<String, Object> encodeWorldbookCharacterFilter(WorldbookCharacterFilter? rule) => {
  'isExclude': rule?.isExclude ?? false,
  'names': rule?.names ?? const <String>[],
  'tags': rule?.tags ?? const <String>[],
};

const _worldbookSettingFields = {
  WorldbookBookSetting.scanDepth: 'scan_depth',
  WorldbookBookSetting.tokenBudget: 'token_budget',
  WorldbookBookSetting.recursiveScanning: 'recursive_scanning',
};

List<Map<String, dynamic>> _worldbookSettingDocuments(WorldbookSource? source) {
  if (source == null) return const [];
  final book = stWorldbookIn(readWorldbookDocument(source.document));
  if (book == null) return const [];
  return _worldbookSettingDocumentsFromBook(book);
}

List<Map<String, dynamic>> _worldbookSettingDocumentsFromBook(
  Map<String, dynamic> book,
) {
  // ST 与 TauriTavern 转换角色书时把整本原书保存在 originalData。
  final original = book['originalData'];
  return [book, if (original is Map<String, dynamic>) original];
}

WorldbookBookSettings _readWorldbookBookSettings(
  List<Map<String, dynamic>> documents,
) {
  Object? field(String key) {
    for (final document in documents) {
      // 显式但无效的当前值不回退到 originalData 内可能过期的声明。
      if (document.containsKey(key)) return document[key];
    }
    return null;
  }

  int? integer(String key, int max) {
    final value = field(key);
    if (value is! num || !value.isFinite || value < 0 || value > max ||
        value != value.truncateToDouble()) {
      return null;
    }
    return value.toInt();
  }

  final recursive = field('recursive_scanning');
  return WorldbookBookSettings(
    scanDepth: integer('scan_depth', WorldbookBookSettings.maxScanDepth),
    tokenBudget: integer('token_budget', WorldbookBookSettings.maxTokenBudget),
    recursiveScanning: recursive is bool ? recursive : null,
  );
}

/// 从已解码并定位的原书投影设置，复用导入与加载过程中的 JSON 对象。
WorldbookBookSettings worldbookBookSettingsFromBook(Map<String, dynamic> book) =>
    _readWorldbookBookSettings(_worldbookSettingDocumentsFromBook(book));

/// 投影合法的原书声明，不补默认值、不修改原文，调用方决定是否采纳。
WorldbookBookSettings worldbookBookSettings(WorldbookSource? source) =>
    _readWorldbookBookSettings(_worldbookSettingDocuments(source));

/// 按实际采纳值诊断差异；没有 Token 计数策略时不应传入已采纳的 Token 预算。
List<WorldbookBookSetting> unappliedWorldbookSettings(
  WorldbookSource? source, {
  WorldbookBookSettings appliedSettings = const WorldbookBookSettings.defaults(),
}) {
  final documents = _worldbookSettingDocuments(source);
  if (documents.isEmpty) return const [];
  final declared = _readWorldbookBookSettings(documents);
  bool applied(WorldbookBookSetting setting) => switch (setting) {
    WorldbookBookSetting.scanDepth => declared.scanDepth != null &&
        declared.scanDepth == appliedSettings.scanDepth,
    WorldbookBookSetting.tokenBudget => declared.tokenBudget != null &&
        declared.tokenBudget == appliedSettings.tokenBudget,
    WorldbookBookSetting.recursiveScanning => declared.recursiveScanning != null &&
        declared.recursiveScanning == appliedSettings.recursiveScanning,
  };
  return [
    for (final field in _worldbookSettingFields.entries)
      if (documents.any((document) => document.containsKey(field.value)) &&
          !applied(field.key))
        field.key,
  ];
}

/// Locates the original book without removing wrapper or card extensions.
Map<String, dynamic>? stWorldbookIn(Map<String, dynamic> root) {
  if (root['entries'] != null) {
    return root;
  }
  final data = root['data'];
  if (data is Map<String, dynamic>) {
    if (data['entries'] != null) {
      return data;
    }
    final embedded = data['character_book'];
    if (embedded is Map<String, dynamic>) {
      return embedded;
    }
  }
  final embedded = root['character_book'];
  return embedded is Map<String, dynamic> ? embedded : null;
}
