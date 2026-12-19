// 世界书与词条在界面上的称呼和一行说明，列表与编辑页共用。
import 'package:nyx/core/l10n/nyx_strings.dart';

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

List<(WorldbookPosition, String)> worldbookPositionOptionsFor([NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return [
    (WorldbookPosition.beforeCharacter, tr('角色设定之前', 'Before Character')),
    (WorldbookPosition.afterCharacter, tr('角色设定之后', 'After Character')),
    (WorldbookPosition.examplesTop, tr('示例对话之前', 'Before Examples')),
    (WorldbookPosition.examplesBottom, tr('示例对话之后', 'After Examples')),
    (WorldbookPosition.atDepth, tr('插入对话', 'In-Chat')),
  ];
}

const worldbookLogicOptions = [
  (WorldbookKeyLogic.andAny, '出现任意一个'),
  (WorldbookKeyLogic.andAll, '全部出现'),
  (WorldbookKeyLogic.notAny, '一个都不出现'),
  (WorldbookKeyLogic.notAll, '没有全部出现'),
];

List<(WorldbookKeyLogic, String)> worldbookLogicOptionsFor([NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return [
    (WorldbookKeyLogic.andAny, tr('出现任意一个', 'AND ANY')),
    (WorldbookKeyLogic.andAll, tr('全部出现', 'AND ALL')),
    (WorldbookKeyLogic.notAny, tr('一个都不出现', 'NOT ANY')),
    (WorldbookKeyLogic.notAll, tr('没有全部出现', 'NOT ALL')),
  ];
}

/// The entry's own name, else what triggers it, else how its text begins.
String worldbookEntryTitle(WorldbookEntry entry, [NyxStrings? s]) {
  if (entry.name.isNotEmpty) return entry.name;
  final sep = s?.isEnglish == true ? ', ' : '、';
  if (entry.keys.isNotEmpty) return entry.keys.join(sep);
  final line = entry.content.trim().split('\n').first.trim();
  return line.isEmpty
      ? (s?.text('未命名词条', 'Untitled Entry') ?? '未命名词条')
      : line;
}

String worldbookExternalPositionLabel(
  WorldbookExternalPosition position, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (position) {
    WorldbookExternalPosition.beforeAuthorNote => tr(
      '作者注释之前',
      "Before Author's Note",
    ),
    WorldbookExternalPosition.afterAuthorNote => tr(
      '作者注释之后',
      "After Author's Note",
    ),
    WorldbookExternalPosition.outlet => tr('Outlet 插槽', 'Outlet Slot'),
    WorldbookExternalPosition.unknown => tr('未识别的位置', 'Unknown Position'),
  };
}

String worldbookMatchSourceLabel(
  WorldbookMatchSource source, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (source) {
    WorldbookMatchSource.characterDescription => tr('角色描述', 'Character Description'),
    WorldbookMatchSource.characterPersonality => tr('角色性格', 'Character Personality'),
    WorldbookMatchSource.characterDepthPrompt => tr('角色深度提示', 'Character Depth Prompt'),
    WorldbookMatchSource.scenario => tr('场景', 'Scenario'),
    WorldbookMatchSource.creatorNotes => tr('创作者备注', 'Creator Notes'),
    WorldbookMatchSource.personaDescription => tr('用户人设', 'User Persona'),
  };
}

String worldbookUnsupportedLabel(
  WorldbookUnsupportedStrategy strategy, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (strategy) {
    WorldbookUnsupportedStrategy.authorNotePosition => tr(
      '作者注释位置',
      "Author's Note position",
    ),
    WorldbookUnsupportedStrategy.outlet => tr(
      'Outlet 插槽名称为空或无效',
      'Empty or invalid Outlet slot name',
    ),
    WorldbookUnsupportedStrategy.unknownPosition => tr(
      '未识别的位置',
      'Unrecognized position',
    ),
    WorldbookUnsupportedStrategy.additionalMatchSources => tr(
      '额外匹配来源',
      'Additional match sources',
    ),
    WorldbookUnsupportedStrategy.vectorMatching => tr('向量匹配', 'Vector matching'),
    WorldbookUnsupportedStrategy.groupScoring => tr('分组评分', 'Group scoring'),
    WorldbookUnsupportedStrategy.characterFilter => tr(
      '无法识别的角色筛选',
      'Unrecognized character filter',
    ),
    WorldbookUnsupportedStrategy.generationTypeFilter => tr(
      '生成类型无效或不受支持',
      'Invalid or unsupported generation type',
    ),
    WorldbookUnsupportedStrategy.automation => tr('自动化调用', 'Automation trigger'),
  };
}

String worldbookGenerationLabel(PromptGenerationMode mode, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (mode) {
    PromptGenerationMode.normal => tr('普通发送', 'Normal'),
    PromptGenerationMode.regenerate => tr('重新生成', 'Regenerate'),
    PromptGenerationMode.continueReply => tr('续写', 'Continue'),
    PromptGenerationMode.impersonate => tr('代答', 'Impersonate'),
  };
}

/// What triggers an entry and where it is sent, in a few words.
String worldbookEntrySummary(WorldbookEntry entry, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  final sep = s?.isEnglish == true ? ', ' : '、';
  final compatibility = entry.compatibility;
  final modes = compatibility.supportedGenerationModes;
  final external = compatibility.position;
  final position = external == null
      ? worldbookPositionOptionsFor(s)
          .firstWhere((option) => option.$1 == entry.position)
          .$2
      : worldbookExternalPositionLabel(external, s);
  return [
    if (entry.constant)
      tr('常驻', 'Constant')
    else if (entry.keys.isEmpty)
      tr('无关键词', 'No keywords')
    else if (entry.name.isNotEmpty)
      entry.keys.join(sep),
    external == null && entry.position == WorldbookPosition.atDepth
        ? tr('$position，深度 ${entry.depth}', '$position, depth ${entry.depth}')
        : external == WorldbookExternalPosition.outlet &&
                entry.compatibility.outletName.isNotEmpty
            ? '$position · ${entry.compatibility.outletName}'
            : position,
    tr('次序 ${entry.order}', 'Order ${entry.order}'),
    if (entry.runtimeSupported &&
        entry.groups.isNotEmpty &&
        compatibility.useGroupScoring)
      tr('组内关键词计分', 'Group scoring'),
    if (entry.runtimeSupported && modes.isNotEmpty)
      modes.map((m) => worldbookGenerationLabel(m, s)).join(sep),
    if (compatibility.characterFilterRule case final filter?)
      filter.isExclude
          ? tr('排除指定角色/标签', 'Exclude specified characters/tags')
          : tr('仅限指定角色/标签', 'Only specified characters/tags'),
    if (compatibility.useProbability && entry.probability < 100)
      tr('概率 ${entry.probability}%', 'Prob ${entry.probability}%'),
    if (!entry.runtimeSupported) tr('暂不参与生成', 'Not active in generation'),
  ].join(' · ');
}

String worldbookSummary(Worldbook book, [NyxStrings? s]) {
  final enabled = book.entries.where((entry) => entry.enabled).length;
  final unsupported = book.entries
      .where((entry) => entry.enabled && !entry.runtimeSupported)
      .length;
  if (s?.isEnglish == true) {
    final suffix = unsupported == 0 ? '' : ' ($unsupported inactive)';
    final entryWord = book.entries.length == 1 ? 'entry' : 'entries';
    return '$enabled / ${book.entries.length} $entryWord enabled$suffix';
  }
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
