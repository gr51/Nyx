// 为复制草稿生成长度合法且不与现有名称重复的新名称。
String modelCopyName(String source, Iterable<String> existing) {
  final names = existing.toSet();
  for (var index = 1; ; index++) {
    final suffix = index == 1 ? '（副本）' : '（副本 $index）';
    final stem = StringBuffer();
    for (final rune in source.runes) {
      final character = String.fromCharCode(rune);
      if (stem.length + character.length > 80 - suffix.length) break;
      stem.write(character);
    }
    final candidate = '${stem.toString().trimRight()}$suffix';
    if (!names.contains(candidate)) return candidate;
  }
}
