// 按会话正则异步投影正文与独立临时推理，分别执行对应目标并隔离过期结果。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';

import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/variables/mvu_patch_engine.dart';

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
/// messages). Without it the turn-only order is kept unchanged.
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
        (
          key: ChatDisplayText.userKey(sessionId, turn.id),
          text: turn.userText,
          isUser: true,
          settled: true,
        ),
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
    for (final entry in entries)
      if (entry.turn case final link?)
        if (entry.isUserSide)
          (
            key: ChatDisplayText.userKey(sessionId, link.state.id),
            text: byId[link.state.id]?.userText ?? entry.record.mes,
            isUser: true,
            settled: true,
          )
        else
          (
            key: ChatDisplayText.replyKey(sessionId, link.state.id),
            text: byId[link.state.id]?.assistantText ?? entry.record.mes,
            isUser: false,
            settled: byId[link.state.id]?.status != ChatTurnStatus.generating,
          )
      else
        (
          key: ChatDisplayText.rowKey(sessionId, entry.record.id),
          text: entry.record.mes,
          isUser: entry.record.role.value == 'user',
          settled: true,
        ),
  ];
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

  /// Standalone rows keep their own stable key so regex and layout treat them
  /// as messages rather than as a turn side.
  static String rowKey(String sessionId, String messageId) =>
      '$sessionId/row/$messageId';

  final ResourceCatalogRepository? _resources;
  final RegexMatcher? _matcher;
  StreamSubscription<void>? _watch;
  bool _disposed = false;

  List<ChatDisplayLine> _lines = const [];
  String? _reasoning;
  String? _reasoningKey;
  int _reasoningRun = 0;
  MacroContext? _macros;
  List<String> _ruleIds = const [];

  /// The catalog's rules by ID; null until read, and after a failed read.
  Map<String, RegexRule>? _catalog;
  int _reads = 0;

  /// The chosen rules that have a say in what is shown, in running order.
  List<RegexRule> _rules = const [];

  /// Counts every change to [_rules]; results of an earlier count are stale.
  int _generation = 0;

  /// Rules that could not be applied, left out until the rules change.
  final _broken = <String>{};
  final _shown = <String, _Shown>{};
  _Shown? _shownReasoning;
  bool _working = false;
  bool _again = false;

  /// Takes in the conversation as it is now, with the rules it has chosen.
  /// [macros] is asked for only where rules are chosen.
  /// Reasoning is rewritten independently and never becomes a conversation line.
  void show(
    List<ChatDisplayLine> lines, {
    required List<String> ruleIds,
    required MacroContext Function() macros,
    String? reasoning,
  }) {
    if (_disposed || _resources == null || _matcher == null) return;
    final reasoningKey = lines.lastOrNull?.key;
    final previousReasoning = _reasoning;
    if (reasoningKey != _reasoningKey ||
        reasoning == null ||
        (previousReasoning != null && !reasoning.startsWith(previousReasoning))) {
      _reasoningRun++;
      _shownReasoning = null;
    }
    _reasoningKey = reasoningKey;
    _lines = lines;
    _reasoning = reasoning;
    _macros = ruleIds.isEmpty ? null : macros();
    if (!listEquals(ruleIds, _ruleIds)) {
      _ruleIds = List.of(ruleIds);
      _resolve();
      if (_catalog == null) unawaited(_reload());
    }
    unawaited(_work());
  }

  /// The text to show for the message under [key], which is kept as [raw].
  /// Until a changed message has been worked out, what it showed before
  /// stays, so that a reply does not flicker while it is written.
  String of(String key, String raw) {
    final shown = _shown[key];
    final candidate =
        shown != null &&
            shown.generation == _generation &&
            (shown.raw == raw || (!shown.settled && raw.startsWith(shown.raw)))
        ? shown.text
        : raw;
    return _stripMvuIfPresent(candidate);
  }

  static String _stripMvuIfPresent(String text) {
    if (!text.contains('<') ||
        !text.toLowerCase().contains('<updatevariable>')) {
      return text;
    }
    return MvuPatchEngine.stripMvuBlocks(text);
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
    // Nothing chosen needs no catalog; it is read once something is.
    if (_ruleIds.isEmpty) {
      _catalog = null;
      return;
    }
    final read = ++_reads;
    try {
      final catalog = await _resources!.read();
      if (_disposed || read != _reads) return;
      _catalog = {for (final rule in catalog.regexRules) rule.id: rule};
    } on ResourceCatalogException {
      // What was read before keeps showing.
      return;
    }
    _resolve();
    unawaited(_work());
  }

  void _resolve() {
    final catalog = _catalog;
    final rules = [
      if (catalog != null)
        for (final id in _ruleIds)
          if (catalog[id] case final rule?
              when rule.enabled && rule.scope != RegexScope.prompt)
            rule,
    ];
    if (listEquals(rules, _rules)) return;
    _rules = rules;
    _generation++;
    _broken.clear();
  }

  Future<void> _work() async {
    if (_working) {
      _again = true;
      return;
    }
    _working = true;
    try {
      do {
        _again = false;
        final changed = await _pass();
        if (_disposed) return;
        if (changed) notifyListeners();
      } while (_again);
    } finally {
      _working = false;
    }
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
    final stale = <({ChatDisplayLine line, int? depth})>[];
    for (final (index, line) in lines.indexed) {
      final depth = byDepth ? lines.length - index - 1 : null;
      final shown = _shown[line.key];
      if (shown == null ||
          shown.raw != line.text ||
          shown.settled != line.settled ||
          shown.depth != depth ||
          shown.generation != generation) {
        stale.add((line: line, depth: depth));
      }
    }
    if (stale.isEmpty && !reasoningStale) return false;
    RegexSubject subject(int index, String text) => (
      text: text,
      placement: stale[index].line.isUser
          ? RegexPlacement.userInput
          : RegexPlacement.aiOutput,
      depth: stale[index].depth,
    );
    final List<String> texts;
    var reasoningText = shownReasoning?.text;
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
        [for (final index in unsettled) subject(index, stale[index].line.text)],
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
    } on RegexFailure catch (failure) {
      if (_disposed || generation != _generation) return false;
      // The conversation stays readable without the rule that failed.
      if (failure.ruleId case final id?) {
        _broken.add(id);
      } else {
        _broken.addAll(rules.map((rule) => rule.id));
      }
      _again = true;
      return false;
    }
    if (_disposed || generation != _generation) return false;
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
    if (!identical(lines, _lines)) return reasoningChanged;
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

  @override
  void dispose() {
    _disposed = true;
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
