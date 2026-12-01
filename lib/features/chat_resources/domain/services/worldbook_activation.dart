// 按世界书规则计算关键词、递归、互斥、预算和会话计时，返回不修改输入的扫描结果。
import 'dart:math';

import 'package:nyx/domain/models/prompt_role.dart';

import '../models/activated_lore.dart';
import '../models/prompt_generation_mode.dart';
import '../models/resource_catalog_snapshot.dart';
import '../models/worldbook_character_filter.dart';
import '../models/worldbook_compatibility.dart';
import '../models/worldbook_entry.dart';
import '../models/worldbook_scan_settings.dart';
import '../models/worldbook_timing.dart';
import 'regex_matcher.dart';
import 'worldbook_keyword_scanner.dart';
import 'worldbook_tokenizer.dart';

export '../models/worldbook_scan_settings.dart';
export 'worldbook_tokenizer.dart';

const _maxPasses = 32;

// Candidates are unique within one evaluation after the (bookId, entryId)
// deduplication below. Keep identity equality: record keys would re-hash the
// entire Worldbook (all entries and source metadata) on every map/set lookup.
final class _Candidate {
  _Candidate({
    required this.book,
    required this.entry,
    required this.fixedScanDepth,
    required this.recursive,
  });

  final Worldbook book;
  final WorldbookEntry entry;
  // 条目深度仍优先；显式会话或书级范围不随最低激活数补扫而扩大。
  final int? fixedScanDepth;
  final bool recursive;
}

final class WorldbookActivationResult {
  WorldbookActivationResult(
    this.lore,
    this.timing, {
    Iterable<String> unappliedTokenBudgetBookIds = const [],
  }) : unappliedTokenBudgetBookIds = Set.unmodifiable(
         unappliedTokenBudgetBookIds,
       );

  final ActivatedLore lore;
  final WorldbookTimingState timing;

  /// 声明了书级 token 预算，但本次没有匹配分词器的资源 ID。
  final Set<String> unappliedTokenBudgetBookIds;
}

ActivatedLore activateWorldbooks({
  required List<Worldbook> books,
  required List<String> messages,
  Map<WorldbookMatchSource, String> sources = const {},
  WorldbookCharacterContext? character,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  PromptGenerationMode generationMode = PromptGenerationMode.normal,
  String Function(String text)? expand,
  WorldbookTokenizer? tokenizer,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
}) => evaluateWorldbooks(
  books: books,
  messages: messages,
  sources: sources,
  character: character,
  settings: settings,
  generationMode: generationMode,
  expand: expand,
  tokenizer: tokenizer,
  random: random,
  onActivated: onActivated,
).lore;

/// Evaluates an attempt without mutating the input timing state. A caller must
/// persist the returned state only after its turn passes the acceptance gate.
WorldbookActivationResult evaluateWorldbooks({
  required List<Worldbook> books,
  required List<String> messages,
  Map<WorldbookMatchSource, String> sources = const {},
  WorldbookCharacterContext? character,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  PromptGenerationMode generationMode = PromptGenerationMode.normal,
  String Function(String text)? expand,
  WorldbookTokenizer? tokenizer,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
  WorldbookTimingState timing = const WorldbookTimingState.empty(),
  int? messageCount,
}) {
  final run = _ScanRun();
  for (final probe in _evaluation(
    books: books,
    messages: messages,
    sources: sources,
    character: character,
    settings: settings,
    generationMode: generationMode,
    expand: expand,
    tokenizer: tokenizer,
    random: random,
    onActivated: onActivated,
    timing: timing,
    messageCount: messageCount,
    run: run,
  )) {
    if (probe.scoring) {
      probe.score = probe.scan.score(
        probe.entry,
        fixedScanDepth: probe.fixedScanDepth,
        allowRecursion: probe.allowRecursion,
      );
    } else {
      probe.matched = probe.scan.matches(
        probe.entry,
        fixedScanDepth: probe.fixedScanDepth,
        allowRecursion: probe.allowRecursion,
      );
    }
  }
  return run.result!;
}

Future<WorldbookActivationResult> evaluateWorldbooksAsync({
  required List<Worldbook> books,
  required List<String> messages,
  Map<WorldbookMatchSource, String> sources = const {},
  WorldbookCharacterContext? character,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  PromptGenerationMode generationMode = PromptGenerationMode.normal,
  String Function(String text)? expand,
  WorldbookTokenizer? tokenizer,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
  WorldbookTimingState timing = const WorldbookTimingState.empty(),
  int? messageCount,
  RegexMatcher? regexMatcher,
}) async {
  final run = _ScanRun();
  for (final probe in _evaluation(
    books: books,
    messages: messages,
    sources: sources,
    character: character,
    settings: settings,
    generationMode: generationMode,
    expand: expand,
    tokenizer: tokenizer,
    random: random,
    onActivated: onActivated,
    timing: timing,
    messageCount: messageCount,
    run: run,
  )) {
    if (probe.scoring) {
      probe.score = await probe.scan.scoreAsync(
        probe.entry,
        regexMatcher,
        fixedScanDepth: probe.fixedScanDepth,
        allowRecursion: probe.allowRecursion,
      );
    } else {
      probe.matched = await probe.scan.matchesAsync(
        probe.entry,
        regexMatcher,
        fixedScanDepth: probe.fixedScanDepth,
        allowRecursion: probe.allowRecursion,
      );
    }
  }
  return run.result!;
}

final class _ScanRun {
  WorldbookActivationResult? result;
}

final class _MatchProbe {
  _MatchProbe(this.scan, this.candidate, {this.scoring = false});
  final WorldbookKeywordScanner scan;
  final _Candidate candidate;
  WorldbookEntry get entry => candidate.entry;
  int? get fixedScanDepth => candidate.fixedScanDepth;
  bool get allowRecursion => candidate.recursive;
  final bool scoring;
  bool matched = false;
  int score = 0;
}

Iterable<_MatchProbe> _evaluation({
  required List<Worldbook> books,
  required List<String> messages,
  Map<WorldbookMatchSource, String> sources = const {},
  WorldbookCharacterContext? character,
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  PromptGenerationMode generationMode = PromptGenerationMode.normal,
  String Function(String text)? expand,
  WorldbookTokenizer? tokenizer,
  Random? random,
  void Function(WorldbookEntry entry, String text)? onActivated,
  WorldbookTimingState timing = const WorldbookTimingState.empty(),
  int? messageCount,
  required _ScanRun run,
}) sync* {
  final candidates = _candidates(books, settings);
  final entries = candidates
      .where((candidate) {
        final compatibility = candidate.entry.compatibility;
        return compatibility.runsFor(generationMode) &&
            (compatibility.characterFilterRule?.allows(character) ?? true);
      })
      .toList(growable: false);
  final dice = random ?? Random();
  String expanded(String text) => expand == null ? text : expand(text);
  final scan = WorldbookKeywordScanner(
    messages,
    settings,
    expanded,
    sources: sources,
  );
  final canRecurse = entries.any((candidate) => candidate.recursive);
  final count = messageCount ?? messages.length;
  if (count < 0) {
    throw ArgumentError.value(count, 'messageCount');
  }
  final effects = <(String, String), WorldbookTimedEffect>{};
  final previous = {for (final effect in timing.effects) effect.key: effect};
  // Generation and character filters gate injection, not the existing clock.
  for (final candidate in candidates) {
    final entry = candidate.entry;
    final old = previous[(candidate.book.id, entry.id)];
    if (old == null ||
        old.revision != candidate.book.revision ||
        old.activatedAt > count ||
        (old.activatedAt == count &&
            generationMode != PromptGenerationMode.continueReply)) {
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
  // 书级词元预算与现有全局准入预算并行，每本书独立保存已入选正文。
  final bookTexts = <String, List<String>>{};
  var used = 0;
  var overflowed = false;
  var recursing = false;
  var depth = settings.scanDepth.clamp(0, WorldbookEntry.maxScanDepth);
  var recursionPasses = 0;
  final delayLevels =
      entries
          .where((candidate) => candidate.recursive)
          .map((candidate) => candidate.entry.recursionDelayLevel)
          .where((level) => level > 0)
          .toSet()
          .toList()
        ..sort();
  var delayIndex = 0;
  var recursionDelayLevel = delayLevels.firstOrNull ?? 0;
  final maximumDepth = min(
    messages.length,
    settings.minimumDepthMax > 0
        ? min(settings.minimumDepthMax, WorldbookEntry.maxScanDepth)
        : WorldbookEntry.maxScanDepth,
  );
  while (true) {
    scan.beginPass(depth, recursing);
    final matching = <_Candidate>[];
    for (final candidate in entries) {
      if (activated.containsKey(candidate) ||
          failed.contains(candidate) ||
          !eligible(candidate) ||
          (recursing && !candidate.recursive)) {
        continue;
      }
      final sticking = sticky(candidate);
      if (!sticking &&
          (recursing
              ? candidate.entry.excludeRecursion ||
                    candidate.entry.recursionDelayLevel > recursionDelayLevel
              : candidate.entry.delayUntilRecursion)) {
        continue;
      }
      if (!sticking && !candidate.entry.constant) {
        final probe = _MatchProbe(scan, candidate);
        yield probe;
        if (!probe.matched) {
          continue;
        }
      }
      matching.add(candidate);
    }
    final now = [
      ...matching.where(sticky),
      ...matching.where((candidate) => !sticky(candidate)),
    ];
    yield* _keepOnePerGroup(now, activated.keys, dice, sticky, scan);
    final added = <String>[];
    for (final candidate in now) {
      final entry = candidate.entry;
      if (overflowed && !entry.ignoreBudget) {
        continue;
      }
      if (!sticky(candidate) &&
          entry.compatibility.useProbability &&
          entry.probability < 100 &&
          dice.nextDouble() * 100 >= entry.probability) {
        failed.add(candidate);
        continue;
      }
      final text = expanded(entry.content);
      final separated = '$text\n';
      final bookId = candidate.book.id;
      final bookLimit = candidate.book.source?.bookSettings.tokenBudget;
      List<String>? acceptedBookTexts;
      if (tokenizer != null && bookLimit != null) {
        acceptedBookTexts = bookTexts.putIfAbsent(bookId, () => []);
        if (!entry.ignoreBudget) {
          final combined = '${acceptedBookTexts.join()}$separated';
          final tokens = tokenizer.countTokens(combined);
          if (tokens < 0) {
            throw StateError('世界书分词器返回了负数');
          }
          if (tokens > bookLimit) {
            failed.add(candidate);
            continue;
          }
        }
      }
      final cost = entry.ignoreBudget ? 0 : settings.tokenEstimator(separated);
      if (cost < 0) {
        throw ArgumentError.value(
          cost,
          'tokenEstimator',
          'Negative entry cost',
        );
      }
      if (!entry.ignoreBudget && used + cost > settings.budget) {
        overflowed = true;
        continue;
      }
      used += cost;
      if (!entry.ignoreBudget) {
        acceptedBookTexts?.add(separated);
      }
      activated[candidate] = text;
      onActivated?.call(entry, text);
      if (candidate.recursive && !entry.preventRecursion) {
        added.add(text);
      }
    }
    if (overflowed) {
      break;
    }
    if (canRecurse) {
      scan.addRecursion(added);
      if (recursionPasses < _maxPasses - 1 &&
          (added.isNotEmpty || (!recursing && scan.hasRecursion))) {
        recursing = true;
        recursionPasses++;
        continue;
      }
    }
    if (settings.minimumActivations <= 0 ||
        activated.length >= settings.minimumActivations ||
        depth >= maximumDepth) {
      // Numeric delay values release priority tiers, not pass counts.
      if (canRecurse &&
          scan.hasRecursion &&
          delayIndex + 1 < delayLevels.length &&
          recursionPasses < _maxPasses - 1) {
        recursionDelayLevel = delayLevels[++delayIndex];
        recursing = true;
        recursionPasses++;
        continue;
      }
      break;
    }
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
  run.result = WorldbookActivationResult(
    _byPosition(entries, activated),
    WorldbookTimingState(effects.values),
    unappliedTokenBudgetBookIds: [
      if (tokenizer == null)
        for (final book in books)
          if (book.source?.bookSettings.tokenBudget != null) book.id,
    ],
  );
}

List<_Candidate> _candidates(
  List<Worldbook> books,
  WorldbookScanSettings settings,
) {
  final seen = <(String, String)>{};
  final entries = <_Candidate>[
    for (final book in books)
      for (final entry in book.entries)
        if (entry.enabled &&
            entry.runtimeSupported &&
            entry.content.trim().isNotEmpty &&
            seen.add((book.id, entry.id)))
          _Candidate(
            book: book,
            entry: entry,
            fixedScanDepth:
                settings.scanDepthOverride ?? book.source?.bookSettings.scanDepth,
            recursive:
                book.source?.bookSettings.recursiveScanning ?? settings.recursive,
          ),
  ];
  final index = {for (var at = 0; at < entries.length; at++) entries[at]: at};
  return index.keys.toList()..sort((a, b) {
    final byOrder = b.entry.order.compareTo(a.entry.order);
    return byOrder != 0 ? byOrder : index[a]!.compareTo(index[b]!);
  });
}

Iterable<_MatchProbe> _keepOnePerGroup(
  List<_Candidate> now,
  Iterable<_Candidate> activated,
  Random dice,
  bool Function(_Candidate) sticky,
  WorldbookKeywordScanner scan,
) sync* {
  final groups = <String, List<_Candidate>>{};
  for (final entry in now) {
    for (final name in entry.entry.groups) {
      (groups[name] ??= []).add(entry);
    }
  }
  if (groups.isEmpty) {
    return;
  }
  final taken = {for (final entry in activated) ...entry.entry.groups};
  final removed = <_Candidate>{};
  final scores = <_Candidate, int>{};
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
    // 只对实际竞争的组计分。未开启计分的候选参与比较但不因低分淘汰。
    if (live.any((member) => member.entry.compatibility.useGroupScoring)) {
      var best = 0;
      for (final member in live) {
        if (!scores.containsKey(member)) {
          final probe = _MatchProbe(scan, member, scoring: true);
          yield probe;
          scores[member] = probe.score;
        }
        best = max(best, scores[member]!);
      }
      live.removeWhere((member) {
        if (member.entry.compatibility.useGroupScoring &&
            scores[member]! < best) {
          removed.add(member);
          return true;
        }
        return false;
      });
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
    if (roll < reached) {
      return entry;
    }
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
  final beforeAuthorNote = <String>[];
  final afterAuthorNote = <String>[];
  final outlets = <String, List<String>>{};
  for (final candidate in ascending) {
    final entry = candidate.entry;
    final text = activated[candidate]!;
    if (text.trim().isEmpty) {
      continue;
    }
    switch (entry.compatibility.position) {
      case WorldbookExternalPosition.beforeAuthorNote:
        beforeAuthorNote.add(text);
        continue;
      case WorldbookExternalPosition.afterAuthorNote:
        afterAuthorNote.add(text);
        continue;
      case WorldbookExternalPosition.outlet ||
          WorldbookExternalPosition.unknown:
        continue;
      case null:
        break;
    }
    if (entry.position == WorldbookPosition.atDepth) {
      (depths[(entry.depth, entry.role)] ??= []).add(text);
    } else {
      (lists[entry.position] ??= []).add(text);
    }
  }
  // ST places each already-sorted activation at the front of its outlet.
  // The final outlet order is therefore the same ascending prompt order used
  // by before/after/example positions, unlike activation priority order.
  for (final candidate in ascending) {
    final compatibility = candidate.entry.compatibility;
    final text = activated[candidate];
    if (compatibility.position == WorldbookExternalPosition.outlet &&
        compatibility.outletName.isNotEmpty &&
        text != null &&
        text.trim().isNotEmpty) {
      (outlets[compatibility.outletName] ??= []).add(text);
    }
  }
  return ActivatedLore(
    beforeAuthorNote: beforeAuthorNote,
    afterAuthorNote: afterAuthorNote,
    outlets: outlets,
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
