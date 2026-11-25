// 按世界书规则从对话中挑出要发送的词条：关键词与附加条件、递归、互斥分组、概率与长度预算。
import 'dart:math';

import 'package:nyx/domain/models/prompt_role.dart';

import '../models/activated_lore.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_entry.dart';

/// What applies to every entry that does not say otherwise.
final class WorldbookScanSettings {
  const WorldbookScanSettings({
    this.scanDepth = 2,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.recursive = true,
    this.budget = 32768,
  });

  /// How many of the latest messages keys are looked for in.
  final int scanDepth;
  final bool caseSensitive;
  final bool matchWholeWords;

  /// Lets the text of activated entries activate further entries.
  final bool recursive;

  /// The most text, in UTF-16 code units, all entries may add together.
  final int budget;
}

/// Entries activating each other end after this many rounds at the latest.
const _maxPasses = 32;
final _regexKey = RegExp(r'^/[\s\S]+?/[gimsuy]*$');

/// Chooses the entries of [books] that [messages] call for and sorts their
/// text by position.
///
/// [messages] is the conversation as scanned, oldest first. Entries are
/// considered by descending order, books and entries breaking ties in the
/// order given. An entry is activated when it is constant, or one of its keys
/// occurs in the messages its scan depth covers and its secondary keys agree.
/// With recursion on, the text of activated entries is scanned as well, round
/// after round, until nothing new turns up. Of the entries activated together
/// in one group one is kept; then each must pass its probability and fit the
/// budget. Once the budget is exceeded only entries ignoring it are added and
/// recursion stops.
///
/// Within a position a higher order ends up later, nearest to the reply;
/// entries of one order stay as listed.
/// [expand] is applied to keys and to the text of activated entries. A key
/// written as a regular expression (`/…/`) is not supported and never matches.
ActivatedLore activateWorldbooks({
  required List<Worldbook> books,
  required List<String> messages,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  String Function(String text)? expand,
  Random? random,
}) {
  final entries = _candidates(books);
  if (entries.isEmpty) return const ActivatedLore.none();
  final dice = random ?? Random();
  String expanded(String text) => expand == null ? text : expand(text);
  final scan = _ScanText(messages, settings, expanded);

  final activated = <WorldbookEntry, String>{};
  final failed = <WorldbookEntry>{};
  var used = 0;
  var overflowed = false;
  var recursing = false;
  for (var pass = 0; pass < _maxPasses; pass++) {
    final now = <WorldbookEntry>[
      for (final entry in entries)
        if (!activated.containsKey(entry) &&
            !failed.contains(entry) &&
            (recursing
                ? !entry.excludeRecursion
                : !entry.delayUntilRecursion) &&
            (entry.constant || scan.matches(entry)))
          entry,
    ];
    _keepOnePerGroup(now, activated.keys, dice);
    final added = <String>[];
    for (final entry in now) {
      if (overflowed && !entry.ignoreBudget) continue;
      if (entry.probability < 100 &&
          dice.nextDouble() * 100 >= entry.probability) {
        failed.add(entry);
        continue;
      }
      final text = expanded(entry.content);
      if (!entry.ignoreBudget && used + text.length + 1 > settings.budget) {
        overflowed = true;
        continue;
      }
      used += text.length + 1;
      activated[entry] = text;
      if (!entry.preventRecursion) added.add(text);
    }
    if (!settings.recursive || overflowed || added.isEmpty) break;
    scan.addRecursion(added);
    recursing = true;
  }
  return _byPosition(entries, activated);
}

/// Enabled entries with text, each book and entry once, by descending order.
List<WorldbookEntry> _candidates(List<Worldbook> books) {
  final seen = <(String, String)>{};
  final entries = <WorldbookEntry>[
    for (final book in books)
      for (final entry in book.entries)
        if (entry.enabled &&
            entry.content.trim().isNotEmpty &&
            seen.add((book.id, entry.id)))
          entry,
  ];
  // List.sort is not stable; the index keeps equal orders as listed.
  final index = {for (var at = 0; at < entries.length; at++) entries[at]: at};
  // Identical entries of two books collapse into one key here, which only
  // drops a duplicate that would have sent the same text twice.
  return index.keys.toList()..sort((a, b) {
    final byOrder = b.order.compareTo(a.order);
    return byOrder != 0 ? byOrder : index[a]!.compareTo(index[b]!);
  });
}

/// Of the entries in [now] that share a group, keeps one: none when the group
/// already has an activated entry, else the first that overrides, else one
/// drawn by weight.
void _keepOnePerGroup(
  List<WorldbookEntry> now,
  Iterable<WorldbookEntry> activated,
  Random dice,
) {
  final groups = <String, List<WorldbookEntry>>{};
  for (final entry in now) {
    for (final name in entry.groups) {
      (groups[name] ??= []).add(entry);
    }
  }
  if (groups.isEmpty) return;
  final taken = {for (final entry in activated) ...entry.groups};
  final removed = <WorldbookEntry>{};
  for (final MapEntry(key: name, value: members) in groups.entries) {
    final live = members.where((entry) => !removed.contains(entry)).toList();
    if (taken.contains(name)) {
      removed.addAll(live);
      continue;
    }
    if (live.length < 2) continue;
    final winner =
        live.where((entry) => entry.groupOverride).firstOrNull ??
        _drawByWeight(live, dice);
    removed.addAll(live.where((entry) => !identical(entry, winner)));
  }
  now.removeWhere(removed.contains);
}

WorldbookEntry _drawByWeight(List<WorldbookEntry> entries, Random dice) {
  final total = entries.fold(0, (sum, entry) => sum + entry.groupWeight);
  final roll = dice.nextDouble() * total;
  var reached = 0;
  for (final entry in entries) {
    reached += entry.groupWeight;
    if (roll <= reached) return entry;
  }
  return entries.last;
}

/// Sorts the text of [activated] into positions. [entries] are all the
/// candidates, highest order first; a higher order ends up later, entries of
/// one order stay as listed. Text for one depth and role becomes one block.
ActivatedLore _byPosition(
  List<WorldbookEntry> entries,
  Map<WorldbookEntry, String> activated,
) {
  final ascending = <WorldbookEntry>[];
  for (var end = entries.length; end > 0;) {
    var start = end - 1;
    while (start > 0 && entries[start - 1].order == entries[end - 1].order) {
      start--;
    }
    ascending.addAll(entries.getRange(start, end).where(activated.containsKey));
    end = start;
  }
  final lists = <WorldbookPosition, List<String>>{};
  final depths = <(int, PromptRole), List<String>>{};
  for (final entry in ascending) {
    final text = activated[entry]!;
    if (text.trim().isEmpty) continue;
    if (entry.position == WorldbookPosition.atDepth) {
      (depths[(entry.depth, entry.role)] ??= []).add(text);
    } else {
      (lists[entry.position] ??= []).add(text);
    }
  }
  return ActivatedLore(
    before: lists[WorldbookPosition.beforeCharacter] ?? const [],
    after: lists[WorldbookPosition.afterCharacter] ?? const [],
    examplesTop: lists[WorldbookPosition.examplesTop] ?? const [],
    examplesBottom: lists[WorldbookPosition.examplesBottom] ?? const [],
    atDepth: [
      for (final MapEntry(key: (depth, role), value: texts) in depths.entries)
        (depth: depth, role: role, text: texts.join('\n')),
    ],
  );
}

/// The text keys are looked for in: the latest messages an entry's scan
/// depth covers, then whatever activated entries added.
final class _ScanText {
  _ScanText(this._messages, this._settings, this._expand);

  final List<String> _messages;
  final WorldbookScanSettings _settings;
  final String Function(String text) _expand;
  final _recursion = <String>[];
  final _texts = <(int, bool), String>{};

  void addRecursion(List<String> texts) {
    _recursion.addAll(texts);
    _texts.clear();
  }

  bool matches(WorldbookEntry entry) {
    final depth = entry.scanDepth ?? _settings.scanDepth;
    if (depth <= 0) return false;
    final caseSensitive = entry.caseSensitive ?? _settings.caseSensitive;
    final text = _texts[(depth, caseSensitive)] ??= _text(depth, caseSensitive);
    final wholeWords = entry.matchWholeWords ?? _settings.matchWholeWords;
    bool has(String key) => _has(text, key, caseSensitive, wholeWords);
    if (!entry.keys.any(has)) return false;
    final secondary = entry.secondaryKeys;
    if (secondary.isEmpty) return true;
    return switch (entry.logic) {
      WorldbookKeyLogic.andAny => secondary.any(has),
      WorldbookKeyLogic.andAll => secondary.every(has),
      WorldbookKeyLogic.notAny => !secondary.any(has),
      WorldbookKeyLogic.notAll => !secondary.every(has),
    };
  }

  String _text(int depth, bool caseSensitive) {
    final from = _messages.length > depth ? _messages.length - depth : 0;
    // Line breaks keep a key from matching across two texts.
    final text = [
      ..._messages.skip(from).toList().reversed,
      ..._recursion,
    ].join('\n');
    return caseSensitive ? text : text.toLowerCase();
  }

  bool _has(String text, String rawKey, bool caseSensitive, bool wholeWords) {
    final expanded = _expand(rawKey).trim();
    if (expanded.isEmpty || _isRegex(expanded)) return false;
    final key = caseSensitive ? expanded : expanded.toLowerCase();
    // A phrase of several words is looked for as written.
    if (!wholeWords || key.contains(_whitespace)) return text.contains(key);
    for (var at = text.indexOf(key); at >= 0; at = text.indexOf(key, at + 1)) {
      final end = at + key.length;
      if ((at == 0 || !_isWordUnit(text.codeUnitAt(at - 1))) &&
          (end == text.length || !_isWordUnit(text.codeUnitAt(end)))) {
        return true;
      }
    }
    return false;
  }
}

final _whitespace = RegExp(r'\s');

/// Whether [key] is a regular expression between slashes that would compile;
/// anything else between slashes is ordinary text.
bool _isRegex(String key) {
  if (!_regexKey.hasMatch(key)) return false;
  try {
    RegExp(key.substring(1, key.lastIndexOf('/')));
    return true;
  } on FormatException {
    return false;
  }
}

/// Letters, digits and the underscore of ASCII. Anything else, CJK included,
/// bounds a word.
bool _isWordUnit(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5a) ||
    (unit >= 0x61 && unit <= 0x7a) ||
    unit == 0x5f;
