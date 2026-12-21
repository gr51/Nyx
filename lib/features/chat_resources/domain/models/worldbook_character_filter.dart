// 定义世界书角色筛选与一次扫描使用的角色身份和标签。
import 'resource_catalog_limits.dart';

final class WorldbookCharacterFilter {
  WorldbookCharacterFilter({
    required this.isExclude,
    List<String> names = const [],
    List<String> tags = const [],
  }) : names = List.unmodifiable(names),
       tags = List.unmodifiable(tags);

  final bool isExclude;
  final List<String> names;
  final List<String> tags;

  bool get hasSelectors => names.isNotEmpty || tags.isNotEmpty;

  static bool validSelectors(List<String> values) =>
      values.length <= ResourceCatalogLimits.keys &&
      values.every((value) =>
          ResourceCatalogLimits.validLabel(value, ResourceCatalogLimits.keyLength));

  static bool validStoredSelectors(List<String> values) =>
      values.every(ResourceCatalogLimits.validStoredLabel);

  bool allows(WorldbookCharacterContext? character) {
    if (!hasSelectors) return true;
    // 缺少角色上下文不等于未命中排除名单。
    if (character == null) return false;
    // ST 将非空名单与标签列表分别筛选，两道条件都必须通过。
    if (names.isNotEmpty &&
        (character.names.isEmpty ||
            names.any(character.names.contains) == isExclude)) {
      return false;
    }
    final currentTags = character.tags;
    return tags.isEmpty ||
        (currentTags != null && tags.any(currentTags.contains) != isExclude);
  }

  @override
  bool operator ==(Object other) =>
      other is WorldbookCharacterFilter &&
      isExclude == other.isExclude &&
      _same(names, other.names) &&
      _same(tags, other.tags);

  @override
  int get hashCode =>
      Object.hash(isExclude, Object.hashAll(names), Object.hashAll(tags));
}

final class WorldbookCharacterContext {
  WorldbookCharacterContext({
    this.name = '',
    Iterable<String> aliases = const [],
    Iterable<String>? tags,
  }) : names = Set.unmodifiable({
         if (name.isNotEmpty) name,
         ...aliases.where((alias) => alias.isNotEmpty),
       }),
       tags = tags == null ? null : Set.unmodifiable(tags);

  final String name;

  /// Exact identifiers, including the card name and any known aliases.
  final Set<String> names;

  /// Null means tags are unknown, not that this character has no tags.
  final Set<String>? tags;
}

bool _same(List<String> a, List<String> b) =>
    a.length == b.length && a.indexed.every((item) => item.$2 == b[item.$1]);
