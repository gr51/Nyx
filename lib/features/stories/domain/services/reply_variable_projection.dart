// 声明回复变量投影的插件挂载点：核心只维护契约与注册表，具体投影语义由启用的插件安装。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../models/chat_message.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_reply.dart';
import '../models/chat_turn.dart';

/// 回复变量投影：从会话基础变量与已授权的选中回复重放，得到只读的会话变量。
/// 实现由插件提供；核心只在读取与授权时调用，不识别任何具体指令格式。
abstract interface class ReplyVariableProjector {
  /// [endBefore] 是不包含的物理回合索引；为 null 时重放到全部回合。
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  });

  /// 用包含本候选旧授权的 [variables] 验证本轮新片段；失败则整段不发布。
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  });
}

/// 只读候选视图。没有增量时引用快照中的来源候选，避免重复传输变量树。
typedef MessageVariableView = ({
  int target,
  int source,
  String key,
  Map<String, Object?>? value,
});

abstract interface class MessageVariableProjector
    implements ReplyVariableProjector {
  MessageVariableView? latestView(
    ChatMessageStream stream,
    List<ChatTurn> turns,
  );
}

/// 每个会话各自的投影实例，插件以闭包形式提供。
typedef ReplyVariableProjectorFactory = ReplyVariableProjector Function();

typedef _ProjectionOwner = ({
  String sessionId,
  Object registration,
  ReplyVariableProjectorFactory create,
  ReplyDirectiveStripper strip,
});

/// 进程级挂载点：优先读取直接安装项，其次读取插件登记表中的声明式投影。
final class ReplyVariableProjection {
  ReplyVariableProjection._();

  static final _owners = <String, _ProjectionOwner>{};
  static var _generation = 0;

  static void Function() install({
    required String owner,
    required String sessionId,
    required ReplyVariableProjectorFactory create,
    required ReplyDirectiveStripper strip,
  }) {
    final registration = Object();
    _owners.remove(owner);
    _owners[owner] = (
      sessionId: sessionId,
      registration: registration,
      create: create,
      strip: strip,
    );
    _generation++;
    return () {
      if (!identical(_owners[owner]?.registration, registration)) return;
      uninstall(owner);
    };
  }

  static void uninstall(String owner) {
    if (_owners.remove(owner) == null) return;
    _generation++;
  }

  static void clear() {
    if (_owners.isEmpty) return;
    _owners.clear();
    _generation++;
  }

  static int get generation =>
      _generation + NyxReplyVariableProjections.instance.generation;

  static bool get isInstalled =>
      _owners.isNotEmpty || NyxReplyVariableProjections.instance.isNotEmpty;

  static bool isInstalledFor(String sessionId) =>
      _ownerFor(sessionId) != null ||
      NyxReplyVariableProjections.instance.activeFor(sessionId) != null;

  static ReplyVariableProjector? createProjector({required String sessionId}) {
    final local = _ownerFor(sessionId);
    if (local != null) return local.create();
    final registered = NyxReplyVariableProjections.instance.activeFor(sessionId);
    if (registered == null) return null;
    return _DeclarativeMessageVariableProjector(
      registered.projection,
      registered.isCurrent,
    );
  }

  static String stripDirectives(String text, {String? sessionId}) {
    if (sessionId == null) return text;
    final local = _ownerFor(sessionId);
    if (local != null) return local.strip(text);
    final registered = NyxReplyVariableProjections.instance.activeFor(sessionId);
    if (registered == null || !registered.isCurrent()) return text;
    return registered.projection.stripDirectives(text);
  }

  static _ProjectionOwner? _ownerFor(String sessionId) {
    if (sessionId.isEmpty) return null;
    _ProjectionOwner? active;
    for (final owner in _owners.values) {
      if (owner.sessionId == sessionId) active = owner;
    }
    return active;
  }
}

final class _DeclarativeMessageVariableProjector
    implements MessageVariableProjector {
  const _DeclarativeMessageVariableProjector(this.projection, this.isCurrent);

  final NyxReplyVariableProjection projection;
  final bool Function() isCurrent;

  @override
  MessageVariableView? latestView(
    ChatMessageStream stream,
    List<ChatTurn> turns,
  ) {
    if (!isCurrent()) return null;
    final key = projection.messageVariableKey;
    if (key == null || stream.turnLinks.length != turns.length) return null;
    final messages = stream.messages;
    var target = -1;
    for (var i = messages.length - 1; i >= 0; i--) {
      final record = messages[i];
      if (record.hidden || record.role != ChatMessageRole.assistant) continue;
      final stored = record.variables[record.swipeId];
      if (target < 0) {
        if (record.isOpening || stored.containsKey(key)) return null;
        target = i;
        continue;
      }
      if (!stored.containsKey(key)) continue;
      final seed = stored[key];
      if (seed is! Map<String, Object?>) return null;
      var next = seed;
      for (final (j, link) in stream.turnLinks.indexed) {
        final index = stream.indexOfId(link.assistantMessageId);
        if (index <= i || index > target || messages[index].hidden) continue;
        final turn = turns[j];
        final row = messages[index];
        if (turn.assistantVisibility == ChatMessageVisibility.deleted ||
            turn.assistantCandidateIds[turn.selectedReply] !=
                row.candidateIds[row.swipeId]) {
          continue;
        }
        final reply = turn.replies[turn.selectedReply];
        if (!_validRanges(reply)) continue;
        for (final range in reply.variableReleaseRanges) {
          try {
            next = projection.applyRange(
              next,
              reply.text,
              range.start,
              range.end,
              null,
            );
          } on FormatException {
            // 片段失败时沿用上一份有效状态。
          }
        }
      }
      return (
        target: target,
        source: i,
        key: key,
        value: identical(next, seed) ? null : next,
      );
    }
    return null;
  }

  @override
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  }) {
    if (!isCurrent()) return false;
    final reply = turn.replies[turn.selectedReply];
    if (turn.assistantVisibility == ChatMessageVisibility.deleted ||
        reply.status != ChatTurnStatus.complete ||
        !_validRanges(reply) ||
        !_validRange(reply.text, range) ||
        reply.variableReleaseRanges.length >=
            ChatReply.maxVariableReleaseRanges ||
        (reply.variableReleaseRanges.isNotEmpty &&
            range.start < reply.variableReleaseRanges.last.end)) {
      return false;
    }
    try {
      projection.applyRange(
        projection.prepareBase(variables),
        reply.text,
        range.start,
        range.end,
        null,
      );
      return true;
    } on FormatException {
      return false;
    }
  }

  @override
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  }) {
    if (!isCurrent()) return Map.unmodifiable(base);
    final end = endBefore ?? turns.length;
    if (end < 0 || end > turns.length) {
      throw RangeError.range(end, 0, turns.length, 'endBefore');
    }
    final Map<String, Object?> detached;
    try {
      detached = projection.prepareBase(base);
    } on FormatException {
      if (projection.preserveInvalidBase) return base;
      rethrow;
    }
    if (end > projection.maxReplayTurns) {
      throw StateError('Reply variable replay turn budget exceeded');
    }
    var units = 0;
    var ranges = 0;
    for (var index = 0; index < end; index++) {
      final turn = turns[index];
      if (turn.assistantVisibility == ChatMessageVisibility.deleted) continue;
      final reply = turn.replies[turn.selectedReply];
      if (!_validRanges(reply) || reply.variableReleaseRanges.isEmpty) continue;
      units += projection.usesRangeCodeUnits
          ? reply.variableReleaseRanges.fold<int>(
              0,
              (sum, range) => sum + range.end - range.start,
            )
          : reply.text.length;
      ranges += reply.variableReleaseRanges.length;
      if (units > projection.maxReplayCodeUnits ||
          ranges > projection.maxReplayRanges) {
        throw StateError('Reply variable replay input budget exceeded');
      }
    }
    var next = detached;
    var blocks = 0;
    for (var index = 0; index < end; index++) {
      final turn = turns[index];
      if (turn.assistantVisibility == ChatMessageVisibility.deleted) continue;
      final reply = turn.replies[turn.selectedReply];
      if (!_validRanges(reply)) continue;
      for (final range in reply.variableReleaseRanges) {
        try {
          next = projection.applyRange(
            next,
            reply.text,
            range.start,
            range.end,
            (count) => blocks += count,
          );
          if (blocks > projection.maxReplayBlocks) {
            throw StateError('Reply variable replay block budget exceeded');
          }
        } on FormatException {
          if (blocks > projection.maxReplayBlocks) {
            throw StateError('Reply variable replay block budget exceeded');
          }
          // 无效片段不发布暂存补丁，后续有效片段仍按当前投影继续。
        }
      }
    }
    return next;
  }
}

bool _validRange(String text, ReplyVariableReleaseRange range) =>
    range.start >= 0 &&
    range.end > range.start &&
    range.end <= text.length &&
    _codePointBoundary(text, range.start) &&
    _codePointBoundary(text, range.end);

bool _codePointBoundary(String text, int offset) =>
    offset == 0 ||
    offset == text.length ||
    !(text.codeUnitAt(offset - 1) >= 0xd800 &&
        text.codeUnitAt(offset - 1) <= 0xdbff &&
        text.codeUnitAt(offset) >= 0xdc00 &&
        text.codeUnitAt(offset) <= 0xdfff);

bool _validRanges(ChatReply reply) {
  if (reply.variableReleaseRanges.length > ChatReply.maxVariableReleaseRanges) {
    return false;
  }
  var end = 0;
  for (final range in reply.variableReleaseRanges) {
    if (!_validRange(reply.text, range) || range.start < end) return false;
    end = range.end;
  }
  return true;
}
