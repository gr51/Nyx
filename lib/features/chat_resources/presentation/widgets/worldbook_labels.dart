// 世界书与词条在界面上的称呼和一行说明，列表与编辑页共用。
import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_compatibility.dart';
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

String worldbookExternalPositionLabel(WorldbookExternalPosition position) =>
    switch (position) {
      WorldbookExternalPosition.beforeAuthorNote => '作者注释之前',
      WorldbookExternalPosition.afterAuthorNote => '作者注释之后',
      WorldbookExternalPosition.outlet => 'Outlet 插槽',
      WorldbookExternalPosition.unknown => '未识别的位置',
    };

String worldbookMatchSourceLabel(WorldbookMatchSource source) => switch (source) {
  WorldbookMatchSource.characterDescription => '角色描述',
  WorldbookMatchSource.characterPersonality => '角色性格',
  WorldbookMatchSource.characterDepthPrompt => '角色深度提示',
  WorldbookMatchSource.scenario => '场景',
  WorldbookMatchSource.creatorNotes => '创作者备注',
  WorldbookMatchSource.personaDescription => '用户人设',
};

String worldbookUnsupportedLabel(WorldbookUnsupportedStrategy strategy) =>
    switch (strategy) {
      WorldbookUnsupportedStrategy.authorNotePosition => '作者注释位置',
      WorldbookUnsupportedStrategy.outlet => 'Outlet 插槽名称为空或无效',
      WorldbookUnsupportedStrategy.unknownPosition => '未识别的位置',
      WorldbookUnsupportedStrategy.additionalMatchSources => '额外匹配来源',
      WorldbookUnsupportedStrategy.vectorMatching => '向量匹配',
      WorldbookUnsupportedStrategy.groupScoring => '分组评分',
      WorldbookUnsupportedStrategy.characterFilter => '无法识别的角色筛选',
      WorldbookUnsupportedStrategy.generationTypeFilter => '生成类型无效或不受支持',
      WorldbookUnsupportedStrategy.automation => '自动化调用',
    };

String worldbookGenerationLabel(PromptGenerationMode mode) => switch (mode) {
  PromptGenerationMode.normal => '普通发送',
  PromptGenerationMode.regenerate => '重新生成',
  PromptGenerationMode.continueReply => '续写',
  PromptGenerationMode.impersonate => '代答',
};

/// What triggers an entry and where it is sent, in a few words.
String worldbookEntrySummary(WorldbookEntry entry) {
  final compatibility = entry.compatibility;
  final modes = compatibility.supportedGenerationModes;
  final external = compatibility.position;
  final position = external == null
      ? worldbookPositionOptions
          .firstWhere((option) => option.$1 == entry.position)
          .$2
      : worldbookExternalPositionLabel(external);
  return [
    if (entry.constant)
      '常驻'
    else if (entry.keys.isEmpty)
      '无关键词'
    else if (entry.name.isNotEmpty)
      entry.keys.join('、'),
    external == null && entry.position == WorldbookPosition.atDepth
        ? '$position，深度 ${entry.depth}'
        : external == WorldbookExternalPosition.outlet && entry.compatibility.outletName.isNotEmpty
            ? '$position · ${entry.compatibility.outletName}' : position,
    '次序 ${entry.order}',
    if (entry.runtimeSupported && entry.groups.isNotEmpty && compatibility.useGroupScoring)
      '组内关键词计分',
    if (entry.runtimeSupported && modes.isNotEmpty)
      modes.map(worldbookGenerationLabel).join('、'),
    if (compatibility.characterFilterRule case final filter?)
      filter.isExclude ? '排除指定角色/标签' : '仅限指定角色/标签',
    if (compatibility.useProbability && entry.probability < 100)
      '概率 ${entry.probability}%',
    if (!entry.runtimeSupported) '暂不参与生成',
  ].join(' · ');
}

String worldbookSummary(Worldbook book) {
  final enabled = book.entries.where((entry) => entry.enabled).length;
  final unsupported = book.entries
      .where((entry) => entry.enabled && !entry.runtimeSupported)
      .length;
  return '启用 $enabled / ${book.entries.length} 个词条'
      '${unsupported == 0 ? '' : '，其中 $unsupported 个暂不参与生成'}';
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
