// 把 SillyTavern 世界书文件或角色卡规范的 lorebook JSON 转成本应用的世界书草稿。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';
import 'import_json.dart';

/// Reads a worldbook exported by SillyTavern (`entries` keyed by number), or
/// a lorebook as character cards carry it (`entries` as a list), bare or
/// wrapped as `lorebook_v3` or inside a card's JSON.
///
/// Each entry keeps its keys, text, trigger, position, order, probability,
/// matching, recursion and group settings. What this app does not act on —
/// timed effects, vector matching, filters by character or generation type —
/// is left out. An entry placed at the author's note is sent in the
/// conversation at the note's usual depth instead; one that waits for an
/// outlet macro, or names a place unknown here, comes in switched off. An
/// entry told to wait for a later round of recursion waits for the first. A
/// card's lorebook entry is on only when it says so, as SillyTavern reads it.
/// The result is an unsaved draft named after the file's own name, else
/// [name], and known as [id], else by a new one.
Worldbook importStWorldbook(
  List<int> bytes, {
  required String name,
  String? id,
  String Function() newId = newOpaqueId,
}) {
  final root = importJsonObject(bytes);
  final book = _bookIn(root);
  final rawEntries = switch (book?['entries']) {
    final Map<String, dynamic> map => map.values,
    final List<dynamic> list => list,
    _ => throw const ResourceImportException(ResourceImportIssue.unrecognized),
  };
  if (rawEntries.length > ResourceCatalogLimits.entries) {
    throw const ResourceImportException(ResourceImportIssue.tooLarge);
  }
  final ids = <String>{};
  String freshId() {
    while (true) {
      final id = newId();
      if (ids.add(id)) return id;
    }
  }

  final worldbook = Worldbook(
    id: id ?? newId(),
    name: importLabel(book!['name'], name.isEmpty ? '导入的世界书' : name),
    entries: [
      for (final raw in rawEntries)
        if (raw is Map<String, dynamic>) _entry(raw, freshId()),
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
Map<String, dynamic>? _bookIn(Map<String, dynamic> root) {
  if (root['entries'] != null) return root;
  final data = root['data'];
  if (data is! Map<String, dynamic>) return null;
  if (data['entries'] != null) return data;
  final embedded = data['character_book'];
  return embedded is Map<String, dynamic> ? embedded : null;
}

// Where SillyTavern numbers the positions of an entry.
const _stBefore = 0;
const _stAfter = 1;
const _stNoteTop = 2;
const _stNoteBottom = 3;
const _stAtDepth = 4;
const _stExamplesTop = 5;
const _stExamplesBottom = 6;

/// The depth an author's note sits at unless moved.
const _noteDepth = 4;

WorldbookEntry _entry(Map<String, dynamic> raw, String id) {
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
  final useProbability = field('useProbability', 'useProbability');
  final delay = field('delayUntilRecursion', 'delay_until_recursion');
  final disabled = raw['disable'];
  final scanDepth = field('scanDepth', 'scan_depth');
  final caseSensitive = field('caseSensitive', 'case_sensitive');
  final wholeWords = field('matchWholeWords', 'match_whole_words');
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
    enabled:
        position != null &&
        (disabled is bool ? !disabled : !fromCard || raw['enabled'] == true),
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
    probability: useProbability == false
        ? 100
        : importBounded(field('probability', 'probability'), 100, 100),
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
  );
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
  if (!number.isFinite) return null;
  return switch (number.round()) {
    _stBefore => (WorldbookPosition.beforeCharacter, null),
    _stAfter => (WorldbookPosition.afterCharacter, null),
    _stNoteTop || _stNoteBottom => (WorldbookPosition.atDepth, _noteDepth),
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
