// 世界书与词条在界面上的称呼和一行说明，列表与编辑页共用。
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';

const worldbookPositionOptions = [
  (WorldbookPosition.beforeCharacter, '角色设定之前'),
  (WorldbookPosition.afterCharacter, '角色设定之后'),
  (WorldbookPosition.examplesTop, '示例对话之前'),
  (WorldbookPosition.examplesBottom, '示例对话之后'),
  (WorldbookPosition.atDepth, '插入对话'),
];

const worldbookLogicOptions = [
  (WorldbookKeyLogic.andAny, '出现任意一个'),
  (WorldbookKeyLogic.andAll, '全部出现'),
  (WorldbookKeyLogic.notAny, '一个都不出现'),
  (WorldbookKeyLogic.notAll, '没有全部出现'),
];

/// The entry's own name, else what triggers it, else how its text begins.
String worldbookEntryTitle(WorldbookEntry entry) {
  if (entry.name.isNotEmpty) return entry.name;
  if (entry.keys.isNotEmpty) return entry.keys.join('、');
  final line = entry.content.trim().split('\n').first.trim();
  return line.isEmpty ? '未命名词条' : line;
}

/// What triggers an entry and where it is sent, in a few words.
String worldbookEntrySummary(WorldbookEntry entry) {
  final position = worldbookPositionOptions
      .firstWhere((option) => option.$1 == entry.position)
      .$2;
  return [
    if (entry.constant)
      '常驻'
    else if (entry.keys.isEmpty)
      '无关键词'
    else if (entry.name.isNotEmpty)
      entry.keys.join('、'),
    entry.position == WorldbookPosition.atDepth
        ? '$position，深度 ${entry.depth}'
        : position,
    '次序 ${entry.order}',
    if (entry.probability < 100) '概率 ${entry.probability}%',
  ].join(' · ');
}

String worldbookSummary(Worldbook book) {
  final enabled = book.entries.where((entry) => entry.enabled).length;
  return '启用 $enabled / ${book.entries.length} 个词条';
}

/// Whether [entry] says [query] in its name, keys or text, whatever the case.
bool worldbookEntryMentions(WorldbookEntry entry, String query) {
  final wanted = query.trim().toLowerCase();
  if (wanted.isEmpty) return true;
  return [
    entry.name,
    ...entry.keys,
    ...entry.secondaryKeys,
    entry.content,
  ].any((text) => text.toLowerCase().contains(wanted));
}
