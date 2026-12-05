// 从会话基础变量和已授权的选中回复重放 MVU，缓存历史前缀和尾轮投影。
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import 'mvu_patch_engine.dart';

import 'package:nyx/features/stories/domain/models/variable_values.dart';

/// 每个会话单独持有一个实例。投影不会把派生变量写回基础变量。
final class ChatMvuState {
  static const _engine = MvuPatchEngine();

  Map<String, Object?>? _base;
  List<_MvuRelease> _prefixReleases = const [];
  Map<String, Object?>? _prefixVariables;
  ({
    _MvuRelease release,
    Map<String, Object?> base,
    Map<String, Object?> variables,
  })?
  _tail;

  /// 用包含本候选旧授权的 [variables] 验证本轮新片段；解析或应用失败则整段不发布。
  static bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  }) {
    final text = turn.assistantText;
    return turn.assistantVisibility != ChatMessageVisibility.deleted &&
        _validRange(text, range) &&
        _tryApply(
              variables,
              text.substring(range.start, range.end),
              turnId: turn.id,
              swipeIndex: turn.selectedReply,
            ) !=
            null;
  }

  /// [endBefore] 是不包含的物理回合索引，不随选中回复或可见性变化。
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  }) {
    final initial = _resolveBase(base);
    if (initial == null) return base;
    final boundary = endBefore ?? turns.length;
    if (boundary <= 0 || turns.isEmpty) return initial;

    // 单独缓存尾轮；续写增量、切换候选或重试均可复用历史前缀。
    final includesTail = boundary >= turns.length;
    final prefix = _projectPrefix(
      initial,
      turns,
      includesTail ? turns.length - 1 : boundary,
    );
    if (!includesTail) return prefix;
    final previous = _tail;
    final release = _releaseFor(turns.last, previous?.release);
    if (release == null) {
      _tail = null;
      return prefix;
    }
    if (previous != null &&
        identical(release, previous.release) &&
        identical(prefix, previous.base)) {
      return previous.variables;
    }
    final variables = _applyRelease(prefix, release);
    _tail = (release: release, base: prefix, variables: variables);
    return variables;
  }

  Map<String, Object?>? _resolveBase(Map<String, Object?> base) {
    final known = _base;
    if (known != null && _sameValue(known, base)) return known;
    _base = null;
    _prefixReleases = const [];
    _prefixVariables = null;
    _tail = null;
    try {
      return _base = VariableValues(base).entries;
    } on ChatSessionFailure {
      // 已有会话数据可能超出 MVU 的变量预算，仅停止投影，不覆盖基础数据。
      return null;
    }
  }

  Map<String, Object?> _projectPrefix(
    Map<String, Object?> base,
    List<ChatTurn> turns,
    int count,
  ) {
    final old = _prefixReleases;
    final next = <_MvuRelease>[];
    var extendsPrevious = true;
    for (var i = 0; i < count; i++) {
      final previous = next.length < old.length ? old[next.length] : null;
      final release = _releaseFor(turns[i], previous);
      if (release == null) continue;
      if (previous != null && !identical(previous, release)) {
        extendsPrevious = false;
      }
      next.add(release);
    }
    final checkpoint = _prefixVariables;
    if (extendsPrevious && next.length == old.length) return checkpoint ?? base;

    var projected = base;
    var start = 0;
    if (extendsPrevious && next.length >= old.length && checkpoint != null) {
      projected = checkpoint;
      start = old.length;
    }
    for (var i = start; i < next.length; i++) {
      projected = _applyRelease(projected, next[i]);
    }
    _prefixReleases = next;
    return _prefixVariables = projected;
  }

  _MvuRelease? _releaseFor(ChatTurn turn, _MvuRelease? previous) {
    if (turn.assistantVisibility == ChatMessageVisibility.deleted) return null;
    final reply = turn.replies[turn.selectedReply];
    final ranges = reply.variableReleaseRanges;
    if (ranges.isEmpty || ranges.length > ChatReply.maxVariableReleaseRanges) {
      return null;
    }
    var previousEnd = 0;
    for (final range in ranges) {
      if (range.start < previousEnd || !_validRange(reply.text, range)) {
        return null;
      }
      previousEnd = range.end;
    }
    // 状态改变不撤销已发布的片段；流式增量不会影响重放缓存。
    if (previous != null &&
        previous.turnId == turn.id &&
        previous.swipeIndex == turn.selectedReply &&
        previous.matches(reply)) {
      return previous;
    }
    return _MvuRelease(turn.id, turn.selectedReply, reply);
  }

  static bool _validRange(String text, ReplyVariableReleaseRange range) =>
      range.start >= 0 &&
      range.end > range.start &&
      range.end <= text.length &&
      range.end - range.start <= MvuPatchEngine.maxInputBytes;

  static Map<String, Object?> _applyRelease(
    Map<String, Object?> variables,
    _MvuRelease release,
  ) {
    var projected = variables;
    for (final text in release.segments) {
      projected =
          _tryApply(
            projected,
            text,
            turnId: release.turnId,
            swipeIndex: release.swipeIndex,
          ) ??
          projected;
    }
    return projected;
  }

  static Map<String, Object?>? _tryApply(
    Map<String, Object?> variables,
    String text, {
    required String turnId,
    required int swipeIndex,
  }) {
    if (!MvuPatchEngine.hasOpeningIn(text, start: 0, end: text.length)) {
      return variables;
    }
    try {
      final batch = _engine.parse(text, turnId: turnId, swipeIndex: swipeIndex);
      if (batch.diagnostics.isNotEmpty) return null;
      if (batch.patches.isEmpty) return variables;
      final result = applyMvuPatch(variables, batch, atomic: true);
      return result.diagnostics.isEmpty ? result.variables : null;
    } on Object {
      // 解析预算或指令异常只影响本条回复，不中断生成或后续回复的重放。
      return null;
    }
  }

  // 左侧已冻结并受 VariableValues 预算约束，比较不会遍历无界或循环的输入。
  static bool _sameValue(Object? left, Object? right) {
    if (identical(left, right)) return true;
    if (left is Map<String, Object?> && right is Map<Object?, Object?>) {
      return left.length == right.length &&
          left.entries.every(
            (entry) =>
                right.containsKey(entry.key) &&
                _sameValue(entry.value, right[entry.key]),
          );
    }
    if (left is List<Object?> && right is List<Object?>) {
      if (left.length != right.length) return false;
      for (var i = 0; i < left.length; i++) {
        if (!_sameValue(left[i], right[i])) return false;
      }
      return true;
    }
    if (left is int) return right is int && left == right;
    if (left is double) {
      return right is double &&
          left == right &&
          left.isNegative == right.isNegative;
    }
    return left == right;
  }
}

final class _MvuRelease {
  _MvuRelease(this.turnId, this.swipeIndex, ChatReply reply)
    : _rawText = reply.text,
      _ranges = reply.variableReleaseRanges,
      segments = [
        for (final range in reply.variableReleaseRanges)
          reply.text.substring(range.start, range.end),
      ];

  final String turnId;
  final int swipeIndex;
  final List<ReplyVariableReleaseRange> _ranges;
  final String _rawText;
  final List<String> segments;

  bool matches(ChatReply reply) {
    final ranges = reply.variableReleaseRanges;
    if (!identical(ranges, _ranges)) {
      if (ranges.length != _ranges.length) return false;
      for (var i = 0; i < _ranges.length; i++) {
        if (ranges[i] != _ranges[i]) return false;
      }
    }
    if (identical(reply.text, _rawText)) return true;
    for (var i = 0; i < _ranges.length; i++) {
      if (!reply.text.startsWith(segments[i], _ranges[i].start)) return false;
    }
    return true;
  }
}
