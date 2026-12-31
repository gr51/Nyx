// 定义独立于角色原文的本地收藏与标签，并校验整理数据的边界。
class CharacterOrganization {
  CharacterOrganization({
    this.isFavorite = false,
    Iterable<String> tags = const [],
  }) : tags = normalizeTags(tags);

  static const maxTags = 20;
  static const maxTagLength = 40;
  final bool isFavorite;
  final List<String> tags;

  bool get isEmpty => !isFavorite && tags.isEmpty;

  CharacterOrganization copyWith({bool? isFavorite, Iterable<String>? tags}) =>
      CharacterOrganization(
        isFavorite: isFavorite ?? this.isFavorite,
        tags: tags ?? this.tags,
      );

  static List<String> normalizeTags(Iterable<String> values) {
    final unique = <String, String>{};
    for (final value in values) {
      final tag = value.trim();
      if (tag.isEmpty) continue;
      if (tag.length > maxTagLength ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(tag)) {
        throw const FormatException('Invalid local tag');
      }
      unique.putIfAbsent(tag.toLowerCase(), () => tag);
      if (unique.length > maxTags) {
        throw const FormatException('Too many local tags');
      }
    }
    return List.unmodifiable(unique.values);
  }

  static bool validId(String id) =>
      RegExp(r'^[a-z0-9][a-z0-9_-]{0,127}$').hasMatch(id);
}
