// 按会话正则异步投影正文与独立临时推理，并按规则及宏上下文隔离显示缓存。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/reply_variable_projection.dart';

/// One message as the conversation holds it. A reply still being written is
/// not [settled]: the rules that rewrite it for keeping have yet to run.
typedef ChatDisplayLine = ({
  String key,
  String text,
  bool isUser,
  bool settled,
});

/// The messages of a conversation from the oldest on, under keys that tell
/// them apart across conversations.
///
/// Pass [entries] to render the canonical message order, including rows that
/// never became a user/assistant pair (narrator, system and script-inserted
/// messages). Without it the turn-only order is kept unchanged. Deleted turn
/// sides are omitted so their tombstones do not shift display-rule depths.
List<ChatDisplayLine> chatDisplayLines({
  required String sessionId,
  required String opening,
  required List<ChatTurn> turns,
  List<ChatMessageStreamEntry>? entries,
}) {
  final head = <ChatDisplayLine>[
    if (opening.trim().isNotEmpty)
      (
        key: ChatDisplayText.openingKey(sessionId),
        text: opening,
        isUser: false,
        settled: true,
      ),
  ];
  if (entries == null) {
    return [
      ...head,
      for (final turn in turns) ...[
        if (turn.userVisibility != ChatMessageVisibility.deleted)
          (
            key: ChatDisplayText.userKey(sessionId, turn.id),
            text: turn.userText,
            isUser: true,
            settled: true,
          ),
        if (turn.assistantVisibility != ChatMessageVisibility.deleted)
          (
            key: ChatDisplayText.replyKey(sessionId, turn.id),
            text: turn.assistantText,
            isUser: false,
            settled: turn.status != ChatTurnStatus.generating,
          ),
      ],
    ];
  }
  final byId = {for (final turn in turns) turn.id: turn};
  return [
    ...head,
    for (final entry in entries) ?_displayEntry(sessionId, entry, byId),
  ];
}

// 删除回合侧沿用页面的移除语义；隐藏、折叠和独立消息仍保留显示深度。
ChatDisplayLine? _displayEntry(
  String sessionId,
  ChatMessageStreamEntry entry,
  Map<String, ChatTurn> turns,
) {
  final link = entry.turn;
  if (link == null) {
    return (
      key: ChatDisplayText.rowKey(sessionId, entry.record.id),
      text: entry.record.mes,
      isUser: entry.record.role.value == 'user',
      settled: true,
    );
  }
  final turn = turns[link.state.id] ?? link.state;
  if (entry.isUserSide) {
    if (turn.userVisibility == ChatMessageVisibility.deleted) return null;
    return (
      key: ChatDisplayText.userKey(sessionId, link.state.id),
      text: turns[link.state.id]?.userText ?? entry.record.mes,
      isUser: true,
      settled: true,
    );
  }
  if (turn.assistantVisibility == ChatMessageVisibility.deleted) return null;
  return (
    key: ChatDisplayText.replyKey(sessionId, link.state.id),
    text: turns[link.state.id]?.assistantText ?? entry.record.mes,
    isUser: false,
    settled: turn.status != ChatTurnStatus.generating,
  );
}

/// What the rules for display make of a conversation. Nothing it works out
/// is kept or sent.
final class ChatDisplayText extends ChangeNotifier {
  ChatDisplayText({ResourceCatalogRepository? resources, RegexMatcher? matcher})
    : _resources = resources,
      _matcher = matcher {
    // A rule edited in the workshop shows at once.
    if (matcher != null) {
      _watch = resources?.changes.listen((_) => unawaited(_reload()));
    }
  }

  static String openingKey(String sessionId) => '$sessionId/opening';
  static String userKey(String sessionId, String turnId) =>
      '$sessionId/user/$turnId';
  static String replyKey(String sessionId, String turnId) =>
      '$sessionId/reply/$turnId';
  static String replyImageKey(String sessionId, ChatTurn turn) {
    final original = replyKey(sessionId, turn.id);
    final candidate = turn.assistantCandidateIds[turn.selectedReply];
    if (candidate == 'candidate-msg-${turn.id}-assistant-0') return original;
    return '$original/candidate/$candidate';
  }

  /// Standalone rows keep their own stable key so regex and layout treat them
  /// as messages rather than as a turn side.
  static String rowKey(String sessionId, String messageId) =>
      '$sessionId/row/$messageId';

  final ResourceCatalogRepository? _resources;
  final RegexMatcher? _matcher;
  StreamSubscription<void>? _watch;
  bool _disposed = false;

  bool get canProject => !_disposed && _resources != null && _matcher != null;

  List<ChatDisplayLine> _lines = const [];
  String? _reasoning;
  String? _reasoningKey;
  int _reasoningRun = 0;
  MacroContext? _macros;
  List<String> _ruleIds = const [];

  /// 全局目录与会话正文覆盖分开缓存，正文覆盖改变也必须使显示正则失效。
  ResourceCatalogSnapshot? _catalog;
  ChatResourceSelection? _selection;
  int _reads = 0;

  /// The chosen rules that have a say in what is shown, in running order.
  List<RegexRule> _rules = const [];

  /// Counts every change to [_rules]; results of an earlier count are stale.
  int _generation = 0;

  /// Rules that could not be applied, left out until the rules change.
  static const _maxCachedSessions = 3;

  static const _maxTimeoutRetries = 2;
  static const _timeoutRetryDelay = Duration(milliseconds: 650);

  final _broken = <String>{};
  final _shown = <String, _Shown>{};
  final _timeoutRetryCounts = <String, int>{};
  Timer? _timeoutRetryTimer;
  final _sessionShownCache =
      <
        String,
        ({
          List<RegexRule> rules,
          MacroContext? macros,
          Map<String, _Shown> shown,
        })
      >{};
  final _strippedCache =
      <String, ({String raw, String? sessionId, int gen, String stripped})>{};
  final _refreshed = <String>{};
  String? _activeSessionId;
  _Shown? _shownReasoning;
  Future<void>? _workInFlight;
  bool _again = false;

  static String? _sessionIdOf(List<ChatDisplayLine> lines) {
    final firstKey = lines.firstOrNull?.key;
    if (firstKey == null) return null;
    final slash = firstKey.indexOf('/');
    return slash > 0 ? firstKey.substring(0, slash) : null;
  }

  void _switchSessionCache(String? nextSessionId) {
    if (nextSessionId == _activeSessionId) return;
    final previousId = _activeSessionId;
    if (previousId != null && _shown.isNotEmpty) {
      _sessionShownCache.remove(previousId);
      _sessionShownCache[previousId] = (
        rules: List.of(_rules),
        macros: _macros,
        shown: Map.of(_shown),
      );
      while (_sessionShownCache.length > _maxCachedSessions) {
        _sessionShownCache.remove(_sessionShownCache.keys.first);
      }
    }
    _activeSessionId = nextSessionId;
    _shown.clear();
    _timeoutRetryTimer?.cancel();
    _timeoutRetryTimer = null;
    _timeoutRetryCounts.clear();
  }

  void _restoreSessionCacheIfValid() {
    final sessionId = _activeSessionId;
    if (sessionId == null || _shown.isNotEmpty) return;
    final cached = _sessionShownCache.remove(sessionId);
    if (cached == null) return;
    if (listEquals(cached.rules, _rules) &&
        _sameMacroContext(cached.macros, _macros)) {
      for (final entry in cached.shown.entries) {
        _shown[entry.key] = _Shown(
          raw: entry.value.raw,
          settled: entry.value.settled,
          depth: entry.value.depth,
          generation: _generation,
          text: entry.value.text,
        );
      }
    }
  }

  /// Takes in the conversation as it is now, with the rules it has chosen.
  /// [macros] is asked for only where rules are chosen.
  /// Reasoning is rewritten independently and never becomes a conversation line.
  void show(
    List<ChatDisplayLine> lines, {
    required List<String> ruleIds,
    required MacroContext Function() macros,
    ChatResourceSelection? selection,
    String? reasoning,
  }) {
    if (_disposed || _resources == null || _matcher == null) return;
    _switchSessionCache(_sessionIdOf(lines));
    final reasoningKey = lines.lastOrNull?.key;
    final previousReasoning = _reasoning;
    if (reasoningKey != _reasoningKey ||
        reasoning == null ||
        (previousReasoning != null &&
            !reasoning.startsWith(previousReasoning))) {
      _reasoningRun++;
      _shownReasoning = null;
    }
    _reasoningKey = reasoningKey;
    _lines = lines;
    _reasoning = reasoning;
    final nextMacros = ruleIds.isEmpty && selection?.usesPresetRegex != true
        ? null
        : macros();
    final macrosChanged = !_sameMacroContext(_macros, nextMacros);
    if (macrosChanged) {
      _generation++;
      _broken.clear();
    }
    _macros = nextMacros;
    if (!listEquals(ruleIds, _ruleIds) || selection != _selection) {
      _ruleIds = List.of(ruleIds);
      _selection = selection;
      _resolve();
      unawaited(_reload());
    }
    _restoreSessionCacheIfValid();
    unawaited(_work());
  }

  // 名字、角色覆盖和变量快照改变时旧结果不可复用；不在每次流式重绘
  // 读取 now() 或推进 random，否则相同正文会无故跳变且每次重写全历史。
  static bool _sameMacroContext(MacroContext? a, MacroContext? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.charName == b.charName &&
        a.userName == b.userName &&
        mapEquals(a.values, b.values) &&
        a.stableSeed == b.stableSeed &&
        a.repeatable == b.repeatable &&
        a.now == b.now &&
        identical(a.random, b.random);
  }

  /// The text to show for the message under [key], which is kept as [raw].
  /// Until a changed message has been worked out, what it showed before
  /// stays, so that a reply does not flicker while it is written.
  /// [sessionId] 是正文所属会话，缺省时保留插件指令，不从显示键推断身份。
  String of(String key, String raw, {String? sessionId}) {
    final shown = _shown[key];
    final candidate =
        shown != null &&
            shown.generation == _generation &&
            (shown.raw == raw ||
                (!shown.settled &&
                    shown.raw.isNotEmpty &&
                    raw.startsWith(shown.raw)))
        ? shown.text
        : raw;
    final gen = ReplyVariableProjection.generation;
    final cached = _strippedCache[key];
    if (cached != null &&
        cached.gen == gen &&
        cached.sessionId == sessionId &&
        identical(cached.raw, candidate)) {
      return cached.stripped;
    }
    final stripped = ReplyVariableProjection.stripDirectives(
      candidate,
      sessionId: sessionId,
    );
    _strippedCache[key] = (
      raw: candidate,
      sessionId: sessionId,
      gen: gen,
      stripped: stripped,
    );
    return stripped;
  }

  /// 使指定正文失效并等待重投影；没有规则时仍通知显示消费者重新渲染该楼层。
  Future<bool> refresh(String key) async {
    if (_disposed) throw StateError('显示投影已关闭');
    if (!_lines.any((line) => line.key == key)) return false;
    // 当前异步计算结束后仍会重算此楼层，不使其他楼层的缓存失效。
    _refreshed.add(key);
    _broken.clear();
    _shown.remove(key);
    if (key == _reasoningKey) {
      _reasoningRun++;
      _shownReasoning = null;
    }
    await _work();
    if (_disposed) throw StateError('显示投影已关闭');
    if (!_lines.any((line) => line.key == key)) return false;
    notifyListeners();
    return true;
  }

  /// The separate, transient reasoning projection; it never joins reply text.
  String reasoningOf(String raw) {
    final shown = _shownReasoning;
    return shown != null &&
            shown.generation == _generation &&
            (shown.raw == raw || raw.startsWith(shown.raw))
        ? shown.text
        : raw;
  }

  Future<void> _reload() async {
    final read = ++_reads;
    final selection = _selection;
    if (_ruleIds.isEmpty && selection?.usesPresetRegex != true) {
      _catalog = null;
      return;
    }
    try {
      final resources = _resources!;
      final ResourceCatalogSnapshot catalog;
      if (resources is ResourceCatalogQueryRepository) {
        final query = resources as ResourceCatalogQueryRepository;
        final ids = selection?.regexRuleIds.toSet() ?? <String>{};
        String? defaultId;
        if (selection != null && selection.usesPresetRegex) {
          final meta = await query.loadMeta();
          if (_disposed || read != _reads) return;
          defaultId = meta.defaultPresetId;
          final prefix = selection.presetRegexPrefix(defaultId);
          if (prefix != null) {
            for (final item in meta.summaries) {
              if (item.kind == ResourceKind.regex &&
                  item.id.startsWith(prefix) &&
                  !selection.hiddenResourceIds.contains(item.id)) {
                ids.add(item.id);
              }
            }
            for (final item
                in selection.bodyOverrides?.regexRules ?? const []) {
              if (item.id.startsWith(prefix) &&
                  !selection.hiddenResourceIds.contains(item.id)) {
                ids.add(item.id);
              }
            }
          }
        }
        ids.addAll(_ruleIds);
        final items = ids.isEmpty
            ? const <CatalogResource>[]
            : await query.loadItems(ids);
        final rulesById = {
          for (final item in items.whereType<RegexRule>()) item.id: item,
        };
        for (final rule in selection?.bodyOverrides?.regexRules ?? const []) {
          if (ids.contains(rule.id) &&
              !selection!.hiddenResourceIds.contains(rule.id)) {
            rulesById[rule.id] = rule;
          }
        }
        final loadedRules = rulesById.values.toList(growable: false);
        final loadedCatalog = ResourceCatalogSnapshot(
          defaultPresetId: defaultId,
          regexRules: loadedRules,
        );
        final requestedIds = selection?.usesPresetRegex == true
            ? selection!
                  .effectiveRegexIds(selection.effectiveCatalog(loadedCatalog))
                  .toSet()
            : ids;
        catalog = ResourceCatalogSnapshot(
          defaultPresetId: defaultId,
          regexRules: [for (final id in requestedIds) ?rulesById[id]],
        );
      } else {
        catalog = await resources.read();
      }
      if (_disposed || read != _reads) return;
      _catalog = catalog;
    } on ResourceCatalogException {
      // What was read before keeps showing.
      return;
    }
    _resolve();
    unawaited(_work());
  }

  void _resolve() {
    final source = _catalog ?? ResourceCatalogSnapshot();
    final effective = _selection?.effectiveCatalog(source) ?? source;
    final catalog = {for (final rule in effective.regexRules) rule.id: rule};
    final ids = _selection?.usesPresetRegex == true
        ? _selection!.effectiveRegexIds(effective)
        : _ruleIds;
    final rules = [
      for (final id in ids)
        if (catalog[id] case final rule?
            when rule.enabled && rule.scope != RegexScope.prompt)
          rule,
    ];
    if (listEquals(rules, _rules)) return;
    _rules = rules;
    _generation++;
    _broken.clear();
    _sessionShownCache.clear();
    _timeoutRetryTimer?.cancel();
    _timeoutRetryTimer = null;
    _timeoutRetryCounts.clear();
  }

  Future<void> _work() {
    final pending = _workInFlight;
    if (pending != null) {
      _again = true;
      return pending;
    }
    late final Future<void> operation;
    operation = _runWork().whenComplete(() {
      if (identical(_workInFlight, operation)) _workInFlight = null;
    });
    _workInFlight = operation;
    return operation;
  }

  Future<void> _runWork() async {
    do {
      _again = false;
      final changed = await _pass();
      if (_disposed) return;
      if (changed) notifyListeners();
    } while (_again);
  }

  /// Works out every message whose text or rules changed. Returns whether
  /// anything shown did.
  Future<bool> _pass() async {
    final lines = _lines;
    final generation = _generation;
    final macros = _macros;
    final rules = [
      for (final rule in _rules)
        if (!_broken.contains(rule.id)) rule,
    ];
    if (rules.isEmpty) {
      final changed = _shown.isNotEmpty || _shownReasoning != null;
      _shown.clear();
      _refreshed.clear();
      _shownReasoning = null;
      return changed;
    }
    final reasoning = _reasoning;
    final reasoningKey = _reasoningKey;
    final reasoningRun = _reasoningRun;
    final shownReasoning = _shownReasoning;
    final reasoningStale =
        (reasoning == null && shownReasoning != null) ||
        (reasoning != null &&
            (shownReasoning == null ||
                shownReasoning.raw != reasoning ||
                shownReasoning.generation != generation));
    // Without depth limits a message reads the same wherever it stands.
    final byDepth = rules.any(
      (rule) => rule.minDepth != null || rule.maxDepth != null,
    );
    final present = {for (final line in lines) line.key};
    _shown.removeWhere((key, _) => !present.contains(key));
    if (_strippedCache.length > 64) {
      _strippedCache.removeWhere((key, _) => !present.contains(key));
    }
    _refreshed.removeWhere((key) => !present.contains(key));
    final stale = <({ChatDisplayLine line, int? depth})>[];
    for (final (index, line) in lines.indexed) {
      final depth = byDepth ? lines.length - index - 1 : null;
      final shown = _shown[line.key];
      if (_refreshed.contains(line.key) ||
          shown == null ||
          shown.raw != line.text ||
          shown.settled != line.settled ||
          shown.depth != depth ||
          shown.generation != generation) {
        stale.add((line: line, depth: depth));
      }
    }
    if (stale.isEmpty && !reasoningStale) return false;
    // 最新回复先按完整会话的深度独立投影，避免历史消息匹配超时丢掉当前卡片。
    if (stale.length > 1 &&
        stale.last.line.key == lines.last.key &&
        !stale.last.line.isUser &&
        stale.last.line.settled) {
      stale.removeRange(0, stale.length - 1);
      _again = true;
    }
    for (final entry in stale) {
      _refreshed.remove(entry.line.key);
    }
    RegexSubject subject(int index, String text) => (
      text: text,
      placement: stale[index].line.isUser
          ? RegexPlacement.userInput
          : RegexPlacement.aiOutput,
      depth: stale[index].depth,
    );
    late final List<String> texts;
    var reasoningText = shownReasoning?.text;
    var timedOut = false;
    while (true) {
      try {
        final rewriter = RegexRewriter(_matcher!);
        if (reasoningStale) {
          if (reasoning == null) {
            reasoningText = null;
          } else {
            final reasoningRewriter = RegexRewriter(
              _matcher,
              order: RegexExecutionOrder.globalPresetScoped,
            );
            // Always start with the complete provider reasoning, not the last
            // rewritten result or an individual delta: matches may span chunks.
            final keptReasoning = await reasoningRewriter.rewriteOne(
              reasoning,
              rules,
              stage: RegexStage.message,
              placement: RegexPlacement.reasoning,
              macros: macros,
            );
            reasoningText = await reasoningRewriter.rewriteOne(
              keptReasoning,
              rules,
              stage: RegexStage.display,
              placement: RegexPlacement.reasoning,
              depth: 0,
              macros: macros,
            );
          }
        }
        // A reply still being written is shown the way it will be kept.
        final unsettled = [
          for (final (index, entry) in stale.indexed)
            if (!entry.line.settled && !entry.line.isUser) index,
        ];
        final kept = await rewriter.rewrite(
          [
            for (final index in unsettled)
              subject(index, stale[index].line.text),
          ],
          rules,
          stage: RegexStage.message,
          macros: macros,
        );
        final written = [for (final entry in stale) entry.line.text];
        for (final (position, index) in unsettled.indexed) {
          written[index] = kept[position];
        }
        texts = await rewriter.rewrite(
          [for (final (index, text) in written.indexed) subject(index, text)],
          rules,
          stage: RegexStage.display,
          macros: macros,
        );
        break;
      } on RegexFailure catch (failure) {
        if (_disposed || generation != _generation) return false;
        if (failure.kind == RegexFailureKind.timeout) {
          timedOut = true;
        }
        // 只有编译错误与输入无关。超时或输出过大只在本批重试时跳过。
        final id = failure.ruleId;
        if (id != null && failure.kind == RegexFailureKind.invalid) {
          _broken.add(id);
        }
        final count = rules.length;
        rules.removeWhere((rule) => rule.id == id);
        if (rules.isEmpty || rules.length == count) {
          texts = [for (final entry in stale) entry.line.text];
          if (reasoningStale) reasoningText = reasoning;
          break;
        }
      }
    }
    if (_disposed || generation != _generation) return false;
    _scheduleTimeoutRetryIfNeeded(
      stale: stale,
      timedOut: timedOut,
      generation: generation,
    );
    var reasoningChanged = false;
    if (reasoningKey == _reasoningKey && reasoningRun == _reasoningRun) {
      _shownReasoning = reasoning == null || reasoningText == null
          ? null
          : _Shown(
              raw: reasoning,
              settled: false,
              depth: 0,
              generation: generation,
              text: reasoningText,
            );
      reasoningChanged = reasoningStale;
    }
    if (identical(lines, _lines)) {
      for (final (index, entry) in stale.indexed) {
        _shown[entry.line.key] = _Shown(
          raw: entry.line.text,
          settled: entry.line.settled,
          depth: entry.depth,
          generation: generation,
          text: texts[index],
        );
      }
      return true;
    }
    // 流式增量到达时只提交仍匹配最新行身份与未落盘前缀的条目，避免整轮输出被持续丢弃。
    final current = _lines;
    final currentByDepth = byDepth;
    final currentLines = <String, ({ChatDisplayLine line, int? depth})>{
      for (final (index, line) in current.indexed)
        line.key: (
          line: line,
          depth: currentByDepth ? current.length - index - 1 : null,
        ),
    };
    var committed = false;
    for (final (index, entry) in stale.indexed) {
      final latest = currentLines[entry.line.key];
      if (latest == null || latest.depth != entry.depth) continue;
      final exact =
          latest.line.text == entry.line.text &&
          latest.line.settled == entry.line.settled;
      final streamingPrefix =
          !entry.line.settled &&
          !latest.line.settled &&
          entry.line.text.isNotEmpty &&
          latest.line.text.startsWith(entry.line.text);
      if (!exact && !streamingPrefix) continue;
      _shown[entry.line.key] = _Shown(
        raw: entry.line.text,
        settled: entry.line.settled,
        depth: entry.depth,
        generation: generation,
        text: texts[index],
      );
      committed = true;
    }
    return committed || reasoningChanged;
  }

  String _retryToken(ChatDisplayLine line, int generation) =>
      '${line.key}|$generation|${line.text.length}|${line.text.hashCode}';

  void _scheduleTimeoutRetryIfNeeded({
    required List<({ChatDisplayLine line, int? depth})> stale,
    required bool timedOut,
    required int generation,
  }) {
    if (!timedOut) {
      for (final entry in stale) {
        if (entry.line.settled && !entry.line.isUser) {
          _timeoutRetryCounts.remove(_retryToken(entry.line, generation));
        }
      }
      return;
    }
    final retryTargets = <String, String>{};
    for (final entry in stale) {
      if (!entry.line.settled || entry.line.isUser) continue;
      final token = _retryToken(entry.line, generation);
      final attempts = _timeoutRetryCounts[token] ?? 0;
      if (attempts >= _maxTimeoutRetries) continue;
      _timeoutRetryCounts[token] = attempts + 1;
      retryTargets[entry.line.key] = entry.line.text;
    }
    if (retryTargets.isEmpty) return;
    _timeoutRetryTimer?.cancel();
    _timeoutRetryTimer = Timer(_timeoutRetryDelay, () {
      _timeoutRetryTimer = null;
      if (_disposed || generation != _generation) return;
      var matched = false;
      for (final line in _lines) {
        final expectedText = retryTargets[line.key];
        if (expectedText != null && line.settled && line.text == expectedText) {
          _refreshed.add(line.key);
          matched = true;
        }
      }
      if (matched) {
        unawaited(_work());
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _timeoutRetryTimer?.cancel();
    _timeoutRetryTimer = null;
    unawaited(_watch?.cancel());
    super.dispose();
  }
}

/// What a message shows, and what that was worked out from.
final class _Shown {
  const _Shown({
    required this.raw,
    required this.settled,
    required this.depth,
    required this.generation,
    required this.text,
  });

  final String raw;
  final bool settled;
  final int? depth;
  final int generation;
  final String text;
}
