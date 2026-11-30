// 导入独立或卡内世界书的有界原文与运行期投影，保留未知字段。
import 'dart:convert';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/worldbook_compatibility.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/worldbook_rules.dart';
import 'import_json.dart' show importBounded, importLabel, importLine;
import 'worldbook_json.dart';

/// Reads a worldbook exported by SillyTavern (`entries` keyed by number), or
/// a lorebook as character cards carry it (`entries` as a list), bare or
/// wrapped as `lorebook_v3` or inside a card's JSON.
///
/// Original documents survive independently of the normalized projection.
/// Unsupported strategies remain enabled in storage but are not injected.
/// The result is an unsaved draft named after the file's own name, else
/// [name], and known as [id], else by a new one.
Worldbook importStWorldbook(
  List<int> bytes, {
  required String name,
  String? id,
  String Function() newId = newOpaqueId,
}) {
  final root = _readImportDocument(bytes);
  final embedded = root['character_book'];
  final book =
      stWorldbookIn(root) ?? (embedded is Map<String, dynamic> ? embedded : null);
  if (book == null) {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
  final data = root['data'];
  final embeddedBook = identical(book, embedded) ||
      (data is Map<String, dynamic> && identical(book, data['character_book']));
  return _projectWorldbook(
    book,
    source: embeddedBook ? book : root,
    name: name,
    id: id,
    newId: newId,
  );
}

/// 收编角色自己的世界书时，只认角色数据内的 character_book。
Worldbook importStCharacterWorldbook(
  List<int> bytes, {
  required String name,
  required String id,
}) {
  final root = _readImportDocument(bytes);
  final fields = switch (root['spec']) {
    'chara_card_v2' || 'chara_card_v3' => root['data'],
    _ => root,
  };
  final book = fields is Map<String, dynamic> ? fields['character_book'] : null;
  if (book is! Map<String, dynamic>) {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
  return _projectWorldbook(
    book,
    source: book,
    name: name,
    id: id,
    newId: newOpaqueId,
  );
}

Map<String, dynamic> _readImportDocument(List<int> bytes) {
  try {
    return readWorldbookJson(bytes);
  } on ResourceCatalogException catch (error) {
    throw ResourceImportException(switch (error.issue) {
      ResourceCatalogIssue.tooLarge => ResourceImportIssue.tooLarge,
      ResourceCatalogIssue.invalid => ResourceImportIssue.unrecognized,
      _ => ResourceImportIssue.unreadable,
    });
  } on FormatException {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
}

Worldbook _projectWorldbook(
  Map<String, dynamic> book, {
  required Map<String, dynamic> source,
  required String name,
  required String? id,
  required String Function() newId,
}) {
  final rawEntries = switch (book['entries']) {
    final Map<String, dynamic> map => map.entries.toList(),
    final List<dynamic> list => [
      for (final (index, value) in list.indexed) MapEntry('$index', value),
    ],
    _ => throw const ResourceImportException(ResourceImportIssue.unrecognized),
  };
  if (rawEntries.length > ResourceCatalogLimits.entries) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  final ids = <String>{};
  String freshId() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = newId();
      if (ResourceCatalogLimits.validId(id) && ids.add(id)) {
        return id;
      }
    }
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }

  final projectedName = importLabel(
    book['name'],
    name.isEmpty ? '导入的世界书' : name,
  );
  final worldbook = Worldbook(
    id: id ?? newId(),
    name: projectedName,
    source: WorldbookSource(
      document: jsonEncode(source),
      projectedName: projectedName,
      bookSettings: worldbookBookSettingsFromBook(book),
    ),
    entries: [
      for (final raw in rawEntries)
        if (raw.value is Map<String, dynamic>)
          projectStWorldbookEntry(
            raw.value as Map<String, dynamic>,
            freshId(),
            sourceKey: raw.key,
          ),
    ],
  );
  switch (checkWorldbook(worldbook)) {
    case WorldbookProblem.tooLarge:
      throw const ResourceImportException(ResourceImportIssue.tooLarge);
    case WorldbookProblem.invalid:
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    case null:
      return worldbook;
  }
}

/// The object that holds the entries, wherever the file keeps it.
// Where SillyTavern numbers the positions of an entry.
const _stBefore = 0;
const _stAfter = 1;
const _stNoteTop = 2;
const _stNoteBottom = 3;
const _stAtDepth = 4;
const _stExamplesTop = 5;
const _stExamplesBottom = 6;

WorldbookEntry projectStWorldbookEntry(
  Map<String, dynamic> raw,
  String id, {
  String? sourceKey,
}) {
  final extensions = switch (raw['extensions']) {
    final Map<String, dynamic> map => map,
    _ => const <String, dynamic>{},
  };
  // A world file names a field one way, a card's lorebook keeps the same
  // under `extensions` in snake case.
  Object? field(String world, String card) => raw[world] ?? extensions[card];
  final fromCard = !raw.containsKey('key');

  final content = raw['content'];
  final text = content is String ? content.replaceAll('\u0000', '') : '';
  if (text.length > ResourceCatalogLimits.entryContent) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  final position = _position(raw, extensions, fromCard: fromCard);
  final delay = field('delayUntilRecursion', 'delay_until_recursion');
  final disabled = raw['disable'];
  final scanDepth = field('scanDepth', 'scan_depth');
  final caseSensitive = field('caseSensitive', 'case_sensitive');
  final wholeWords = field('matchWholeWords', 'match_whole_words');
  final character = stWorldbookCharacterFilter(raw);
  final generation = stWorldbookGenerationFilter(raw);
  return WorldbookEntry(
    id: id,
    name: importLine(raw['comment'] ?? raw['name']),
    keys: _keys(raw['key'] ?? raw['keys']),
    // Secondary keys only count while the entry is marked selective.
    secondaryKeys: raw['selective'] == true
        ? _keys(raw['keysecondary'] ?? raw['secondary_keys'])
        : const [],
    logic: switch (field('selectiveLogic', 'selectiveLogic')) {
      1 => WorldbookKeyLogic.notAll,
      2 => WorldbookKeyLogic.notAny,
      3 => WorldbookKeyLogic.andAll,
      _ => WorldbookKeyLogic.andAny,
    },
    content: text,
    constant: raw['constant'] == true,
    enabled: disabled is bool ? !disabled : !fromCard || raw['enabled'] == true,
    order: importBounded(
      raw['order'] ?? raw['insertion_order'],
      WorldbookEntry.defaultOrder,
      WorldbookEntry.maxOrder,
    ),
    position: position?.$1 ?? WorldbookPosition.beforeCharacter,
    depth:
        position?.$2 ??
        importBounded(
          field('depth', 'depth'),
          WorldbookEntry.defaultDepth,
          WorldbookEntry.maxDepth,
        ),
    role: switch (field('role', 'role')) {
      1 => PromptRole.user,
      2 => PromptRole.assistant,
      _ => PromptRole.system,
    },
    probability: importBounded(field('probability', 'probability'), 100, 100),
    caseSensitive: caseSensitive is bool ? caseSensitive : null,
    matchWholeWords: wholeWords is bool ? wholeWords : null,
    scanDepth: scanDepth is num && scanDepth.isFinite
        ? scanDepth.round().clamp(0, WorldbookEntry.maxScanDepth)
        : null,
    excludeRecursion: field('excludeRecursion', 'exclude_recursion') == true,
    preventRecursion: field('preventRecursion', 'prevent_recursion') == true,
    // Newer files give the recursion level to wait for instead of a switch.
    delayUntilRecursion: delay == true || (delay is num && delay > 0),
    sticky: _timing(field('sticky', 'sticky')),
    cooldown: _timing(field('cooldown', 'cooldown')),
    delay: _timing(field('delay', 'delay')),
    ignoreBudget: field('ignoreBudget', 'ignore_budget') == true,
    group: importLine(
      field('group', 'group'),
      max: ResourceCatalogLimits.keyLength,
    ),
    groupOverride: field('groupOverride', 'group_override') == true,
    groupWeight: importBounded(
      field('groupWeight', 'group_weight'),
      WorldbookEntry.defaultGroupWeight,
      WorldbookEntry.maxGroupWeight,
      min: 1,
    ),
    compatibility: WorldbookEntryCompatibility(
      document: jsonEncode(raw),
      sourceKey: sourceKey,
      position: _externalPosition(raw, extensions),
      recursionDelayLevel: delay is num && delay.isFinite && delay > 0
          ? delay.clamp(1, WorldbookEntry.maxTiming)
          : null,
      useProbability: field('useProbability', 'useProbability') != false,
      matchSources: {
        for (final source in WorldbookMatchSource.values)
          if (field(stMatchFields[source]!.$1, stMatchFields[source]!.$2) ==
              true)
            source,
      },
      automationId: importLine(
        field('automationId', 'automation_id'),
        max: ResourceCatalogLimits.keyLength,
      ),
      vectorized: field('vectorized', 'vectorized') == true,
      useGroupScoring: field('useGroupScoring', 'use_group_scoring') == true,
      characterFilter: character.blocked,
      characterFilterRule: character.rule,
      generationTypeFilter: generation.restricted,
      triggers: generation.names,
      outletName: stWorldbookOutletName(field('outletName', 'outlet_name')),
    ),
  );
}

/// 保留原文中的无效条件，但不将它们投影成无限制或近似匹配。
({bool restricted, List<String> names}) stWorldbookGenerationFilter(
  Map<String, dynamic> raw,
) {
  final extensions = raw['extensions'];
  final value =
      raw['triggers'] ??
      (extensions is Map<String, dynamic> ? extensions['triggers'] : null);
  if (value is! List) return (restricted: value != null, names: const []);
  final supported = {
    for (final mode in PromptGenerationMode.values)
      if (value.contains(mode.externalName)) mode.externalName,
  };
  const maxNames = 64;
  final names = <String>{};
  var remainingUnknown = maxNames - supported.length;
  for (final name in value) {
    if (name is! String ||
        name.isEmpty ||
        name.length > ResourceCatalogLimits.keyLength ||
        _controlCharacters.hasMatch(name)) {
      continue;
    }
    if (supported.contains(name)) {
      names.add(name);
    } else if (remainingUnknown > 0 && names.add(name)) {
      remainingUnknown--;
    }
    if (names.length == maxNames) break;
  }
  return (restricted: value.isNotEmpty, names: names.toList());
}

final _controlCharacters = RegExp(r'[\x00-\x1f\x7f]');

const stMatchFields = <WorldbookMatchSource, (String, String)>{
  WorldbookMatchSource.characterDescription: (
    'matchCharacterDescription',
    'match_character_description',
  ),
  WorldbookMatchSource.characterPersonality: (
    'matchCharacterPersonality',
    'match_character_personality',
  ),
  WorldbookMatchSource.characterDepthPrompt: (
    'matchCharacterDepthPrompt',
    'match_character_depth_prompt',
  ),
  WorldbookMatchSource.scenario: ('matchScenario', 'match_scenario'),
  WorldbookMatchSource.creatorNotes: (
    'matchCreatorNotes',
    'match_creator_notes',
  ),
  WorldbookMatchSource.personaDescription: (
    'matchPersonaDescription',
    'match_persona_description',
  ),
};

// Outlet names are identifiers: never truncate or normalize one into another.
String stWorldbookOutletName(Object? value) =>
    value is String &&
        value.length <= ResourceCatalogLimits.keyLength &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)
    ? value
    : '';

WorldbookExternalPosition? _externalPosition(
  Map<String, dynamic> raw,
  Map<String, dynamic> extensions,
) {
  final named = raw['position'];
  final value = named is num ? named : extensions['position'] ?? named;
  return switch (value) {
    2 => WorldbookExternalPosition.beforeAuthorNote,
    3 => WorldbookExternalPosition.afterAuthorNote,
    7 => WorldbookExternalPosition.outlet,
    null || 'before_char' || 'after_char' || 0 || 1 || 4 || 5 || 6 => null,
    _ => WorldbookExternalPosition.unknown,
  };
}

int? _timing(Object? value) => value is num && value.isFinite && value >= 1
    ? value.round().clamp(1, WorldbookEntry.maxTiming)
    : null;

/// Where the entry is sent, with the depth that position fixes if any.
/// Null for an entry SillyTavern would not send by itself: one that is only
/// sent where an outlet macro asks for it, or whose place is none it knows.
(WorldbookPosition, int?)? _position(
  Map<String, dynamic> raw,
  Map<String, dynamic> extensions, {
  required bool fromCard,
}) {
  final named = raw['position'];
  final number = named is num ? named : extensions['position'];
  if (number is! num) {
    // A card's lorebook without the extension knows two places only, and
    // means the second unless it names the first. A world file always has a
    // number; one that lost it falls back to the first place.
    return (
      named == 'before_char' || !fromCard
          ? WorldbookPosition.beforeCharacter
          : WorldbookPosition.afterCharacter,
      null,
    );
  }
  if (!number.isFinite || number != number.round()) {
    return null;
  }
  return switch (number.round()) {
    _stBefore => (WorldbookPosition.beforeCharacter, null),
    _stAfter => (WorldbookPosition.afterCharacter, null),
    _stNoteTop || _stNoteBottom => (WorldbookPosition.beforeCharacter, null),
    _stAtDepth => (WorldbookPosition.atDepth, null),
    _stExamplesTop => (WorldbookPosition.examplesTop, null),
    _stExamplesBottom => (WorldbookPosition.examplesBottom, null),
    _ => null,
  };
}

/// Keys as a list or, in old files, as one comma-separated text: trimmed,
/// without blanks and repeats, and no more than an entry holds. A key longer
/// than an entry holds is left out, since a shortened one would match text
/// the whole key does not.
List<String> _keys(Object? value) {
  final raw = switch (value) {
    final List<dynamic> list => list.whereType<String>(),
    final String text => text.split(','),
    _ => const <String>[],
  };
  return {
    for (final key in raw)
      if (importLine(key, max: key.length) case final line
          when line.isNotEmpty &&
              line.length <= ResourceCatalogLimits.keyLength)
        line,
  }.take(ResourceCatalogLimits.keys).toList();
}
