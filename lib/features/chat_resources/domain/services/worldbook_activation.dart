// 按世界书规则计算关键词、递归、互斥、预算和会话计时，返回不修改输入的扫描结果。
import 'dart:math';

import 'package:nyx/domain/models/prompt_role.dart';

import '../models/activated_lore.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_entry.dart';
import '../models/worldbook_timing.dart';

final class WorldbookScanSettings {
  const WorldbookScanSettings({
    this.scanDepth = 2,
    this.caseSensitive = false,
    this.matchWholeWords = false,
    this.recursive = true,
    this.budget = 32768,
    this.minimumActivations = 0,
    this.minimumDepthMax = 0,
  });

  final int scanDepth;
  final bool caseSensitive;
  final bool matchWholeWords;
  final bool recursive;

  /// Admission budget in UTF-16 code units, not provider token usage.
  final int budget;
  final int minimumActivations;
  final int minimumDepthMax;
}

const _maxPasses = 32;
final _regexKey = RegExp(r'^/[\s\S]+?/[gimsuy]*$');

typedef _Candidate = ({Worldbook book, WorldbookEntry entry});

final class WorldbookActivationResult {
  const WorldbookActivationResult(this.lore, this.timing);

  final ActivatedLore lore;
  final WorldbookTimingState timing;
}

ActivatedLore activateWorldbooks({
  required List<Worldbook> books,
  required List<String> messages,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  String Function(String text)? expand,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
}) => evaluateWorldbooks(
  books: books,
  messages: messages,
  settings: settings,
  expand: expand,
  random: random,
  onActivated: onActivated,
).lore;

/// Evaluates an attempt without mutating the input timing state. A caller must
/// persist the returned state only after its turn passes the acceptance gate.
WorldbookActivationResult evaluateWorldbooks({
  required List<Worldbook> books,
  required List<String> messages,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  String Function(String text)? expand,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
  WorldbookTimingState timing = const WorldbookTimingState.empty(),
  int? messageCount,
}) {
  final entries = _candidates(books);
  final dice = random ?? Random();
  String expanded(String text) => expand == null ? text : expand(text);
  final scan = _ScanText(messages, settings, expanded);
  final count = messageCount ?? messages.length;
  if (count < 0) throw ArgumentError.value(count, 'messageCount');
  final effects = <(String, String), WorldbookTimedEffect>{};
  final previous = {for (final effect in timing.effects) effect.key: effect};
  for (final candidate in entries) {
    final entry = candidate.entry;
    final old = previous[(candidate.book.id, entry.id)];
    if (old == null ||
        old.revision != candidate.book.revision ||
        old.activatedAt >= count) {
      continue;
    }
    var next = old;
    if (old.stickyUntil > old.activatedAt &&
        count >= old.stickyUntil &&
        old.cooldownUntil == 0) {
      // Count may jump when a whole turn is accepted. Cooldown still starts at
      // the exact sticky boundary, not at the next evaluation's message count.
      next = WorldbookTimedEffect(
        bookId: old.bookId,
        entryId: old.entryId,
        revision: old.revision,
        activatedAt: old.activatedAt,
        stickyUntil: old.stickyUntil,
        cooldownUntil: old.stickyUntil + (entry.cooldown ?? 0),
      );
    }
    if (count < next.stickyUntil || count < next.cooldownUntil) {
      effects[next.key] = next;
    }
  }
  bool sticky(_Candidate candidate) =>
      count <
      (effects[(candidate.book.id, candidate.entry.id)]?.stickyUntil ?? 0);
  bool eligible(_Candidate candidate) =>
      count >= (candidate.entry.delay ?? 0) &&
      (sticky(candidate) ||
          count >=
              (effects[(candidate.book.id, candidate.entry.id)]
                      ?.cooldownUntil ??
                  0));

  final activated = <_Candidate, String>{};
  final failed = <_Candidate>{};
  var used = 0;
  var overflowed = false;
  var recursing = false;
  var depth = settings.scanDepth.clamp(0, WorldbookEntry.maxScanDepth);
  var recursionPasses = 0;
  final maximumDepth = min(
    messages.length,
    settings.minimumDepthMax > 0
        ? min(settings.minimumDepthMax, WorldbookEntry.maxScanDepth)
        : WorldbookEntry.maxScanDepth,
  );
  while (true) {
    scan.beginPass(depth, recursing);
    final matching = <_Candidate>[
      for (final candidate in entries)
        if (!activated.containsKey(candidate) &&
            !failed.contains(candidate) &&
            eligible(candidate) &&
            (sticky(candidate) ||
                (recursing
                    ? !candidate.entry.excludeRecursion
                    : !candidate.entry.delayUntilRecursion)) &&
            (sticky(candidate) ||
                candidate.entry.constant ||
                scan.matches(candidate.entry)))
          candidate,
    ];
    final now = [
      ...matching.where(sticky),
      ...matching.where((candidate) => !sticky(candidate)),
    ];
    _keepOnePerGroup(now, activated.keys, dice, sticky);
    final added = <String>[];
    for (final candidate in now) {
      final entry = candidate.entry;
      if (overflowed && !entry.ignoreBudget) continue;
      if (!sticky(candidate) &&
          entry.probability < 100 &&
          dice.nextDouble() * 100 >= entry.probability) {
        failed.add(candidate);
        continue;
      }
      final text = expanded(entry.content);
      if (!entry.ignoreBudget && used + text.length + 1 > settings.budget) {
        overflowed = true;
        continue;
      }
      used += text.length + 1;
      activated[candidate] = text;
      onActivated?.call(entry, text);
      if (!entry.preventRecursion) added.add(text);
    }
    if (overflowed) break;
    if (settings.recursive) {
      scan.addRecursion(added);
      if (recursionPasses < _maxPasses &&
          (added.isNotEmpty || (!recursing && scan.hasRecursion))) {
        recursing = true;
        recursionPasses++;
        continue;
      }
    }
    if (settings.minimumActivations <= 0 ||
        activated.length >= settings.minimumActivations ||
        depth >= maximumDepth)
      break;
    depth++;
    recursing = false;
  }
  for (final candidate in activated.keys) {
    final entry = candidate.entry;
    final key = (candidate.book.id, entry.id);
    if (sticky(candidate) ||
        ((entry.sticky ?? 0) == 0 && (entry.cooldown ?? 0) == 0)) {
      continue;
    }
    effects[key] = WorldbookTimedEffect(
      bookId: candidate.book.id,
      entryId: entry.id,
      revision: candidate.book.revision,
      activatedAt: count,
      stickyUntil: count + (entry.sticky ?? 0),
      cooldownUntil: (entry.sticky ?? 0) > 0
          ? 0
          : count + (entry.cooldown ?? 0),
    );
  }
  return WorldbookActivationResult(
    _byPosition(entries, activated),
    WorldbookTimingState(effects.values),
  );
}

List<_Candidate> _candidates(List<Worldbook> books) {
  final seen = <(String, String)>{};
  final entries = <_Candidate>[
    for (final book in books)
      for (final entry in book.entries)
        if (entry.enabled &&
            entry.content.trim().isNotEmpty &&
            seen.add((book.id, entry.id)))
          (book: book, entry: entry),
  ];
  final index = {for (var at = 0; at < entries.length; at++) entries[at]: at};
  return index.keys.toList()..sort((a, b) {
    final byOrder = b.entry.order.compareTo(a.entry.order);
    return byOrder != 0 ? byOrder : index[a]!.compareTo(index[b]!);
  });
}

void _keepOnePerGroup(
  List<_Candidate> now,
  Iterable<_Candidate> activated,
  Random dice,
  bool Function(_Candidate) sticky,
) {
  final groups = <String, List<_Candidate>>{};
  for (final entry in now) {
    for (final name in entry.entry.groups) {
      (groups[name] ??= []).add(entry);
    }
  }
  if (groups.isEmpty) return;
  final taken = {for (final entry in activated) ...entry.entry.groups};
  final removed = <_Candidate>{};
  for (final MapEntry(key: name, value: members) in groups.entries) {
    final live = members.where((entry) => !removed.contains(entry)).toList();
    if (taken.contains(name)) {
      removed.addAll(live);
      continue;
    }
    final sticking = live.where(sticky).toList();
    if (sticking.isNotEmpty) {
      removed.addAll(live.where((entry) => !sticky(entry)));
      continue;
    }
    if (live.length < 2) continue;
    final winner =
        live.where((entry) => entry.entry.groupOverride).firstOrNull ??
        _drawByWeight(live, dice);
    removed.addAll(live.where((entry) => entry != winner));
  }
  now.removeWhere(removed.contains);
}

_Candidate _drawByWeight(List<_Candidate> entries, Random dice) {
  final total = entries.fold(0, (sum, entry) => sum + entry.entry.groupWeight);
  final roll = dice.nextDouble() * total;
  var reached = 0;
  for (final entry in entries) {
    reached += entry.entry.groupWeight;
    if (roll < reached) return entry;
  }
  return entries.last;
}

ActivatedLore _byPosition(
  List<_Candidate> entries,
  Map<_Candidate, String> activated,
) {
  final ascending = <_Candidate>[];
  for (var end = entries.length; end > 0;) {
    var start = end - 1;
    while (start > 0 &&
        entries[start - 1].entry.order == entries[end - 1].entry.order) {
      start--;
    }
    ascending.addAll(entries.getRange(start, end).where(activated.containsKey));
    end = start;
  }
  final lists = <WorldbookPosition, List<String>>{};
  final depths = <(int, PromptRole), List<String>>{};
  for (final candidate in ascending) {
    final entry = candidate.entry;
    final text = activated[candidate]!;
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

final class _ScanText {
  _ScanText(this._messages, this._settings, this._expand);

  final List<String> _messages;
  final WorldbookScanSettings _settings;
  final String Function(String text) _expand;
  final _recursion = <String>[];
  final _texts = <(int, bool), String>{};
  var _depth = 0;
  var _includeRecursion = false;

  bool get hasRecursion => _recursion.isNotEmpty;

  void beginPass(int depth, bool includeRecursion) {
    _depth = depth;
    _includeRecursion = includeRecursion;
    _texts.clear();
  }

  void addRecursion(List<String> texts) {
    _recursion.addAll(texts);
    _texts.clear();
  }

  bool matches(WorldbookEntry entry) {
    final depth = (entry.scanDepth ?? _depth).clamp(
      0,
      WorldbookEntry.maxScanDepth,
    );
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
    final text = [
      ..._messages.skip(from).toList().reversed,
      if (_includeRecursion) ..._recursion,
    ].join('\n');
    return caseSensitive ? text : text.toLowerCase();
  }

  bool _has(String text, String rawKey, bool caseSensitive, bool wholeWords) {
    final expanded = _expand(rawKey).trim();
    if (expanded.isEmpty || _isRegex(expanded)) return false;
    final key = caseSensitive ? expanded : expanded.toLowerCase();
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

bool _isRegex(String key) {
  if (!_regexKey.hasMatch(key)) return false;
  try {
    RegExp(key.substring(1, key.lastIndexOf('/')));
    return true;
  } on FormatException {
    return false;
  }
}

bool _isWordUnit(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5a) ||
    (unit >= 0x61 && unit <= 0x7a) ||
    unit == 0x5f;
