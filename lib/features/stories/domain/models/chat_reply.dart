// 保存候选回复的正文、生成状态、冻结配置及插件认可的回复变量释放区间。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

enum ChatTurnStatus { generating, complete, failed, stopped, truncated }

/// 插件认可用于回复变量投影的正文范围；左闭右开，偏移单位为 UTF-16。
/// 核心只保存范围及随正文编辑迁移，不解析其中的内容。
typedef ReplyVariableReleaseRange = ({int start, int end});

final class ChatReply {
  /// [resourcePins] and [variableReleaseRanges] are immutable lists shared by copies.
  const ChatReply({
    this.text = '',
    this.status = ChatTurnStatus.generating,
    this.failure,
    this.routing,
    this.resourcePins,
    this.sampling,
    this.variableReleaseRanges = const [],
  });

  static const maxVariableReleaseRanges = 16;

  final String text;
  final ChatTurnStatus status;
  final ChatFailureKind? failure;
  final ChatTurnRouting? routing;
  final List<ChatResourcePin>? resourcePins;
  final SamplingParameters? sampling;

  /// 各片段按正文顺序排列，由当前启用的投影插件独立解释。
  final List<ReplyVariableReleaseRange> variableReleaseRanges;

  /// 用于移除或还原链接正文，不能修改授权区间。
  ChatReply withText(String value) =>
      _withTextAndRanges(value, variableReleaseRanges);

  ChatReply withVariableReleaseRanges(
    Iterable<ReplyVariableReleaseRange> value,
  ) => _withTextAndRanges(text, List.unmodifiable(value));

  /// 未改变的片段随正文迁移；已完成回复只在单个完整授权片段内继承编辑后的范围。
  ChatReply withEditedText(String value) {
    if (value == text || variableReleaseRanges.isEmpty) return withText(value);
    var prefix = 0;
    while (prefix < text.length &&
        prefix < value.length &&
        text.codeUnitAt(prefix) == value.codeUnitAt(prefix)) {
      prefix++;
    }
    var oldEnd = text.length;
    var newEnd = value.length;
    while (oldEnd > prefix &&
        newEnd > prefix &&
        text.codeUnitAt(oldEnd - 1) == value.codeUnitAt(newEnd - 1)) {
      oldEnd--;
      newEnd--;
    }
    final shift = newEnd - oldEnd;
    final retained = <ReplyVariableReleaseRange>[];
    for (final range in variableReleaseRanges) {
      if (status == ChatTurnStatus.complete &&
          range.start <= prefix &&
          oldEnd <= range.end &&
          (prefix < range.end || prefix == text.length)) {
        final end = range.end + shift;
        if (end > range.start) retained.add((start: range.start, end: end));
      } else if (range.end <= prefix) {
        retained.add(range);
      } else if (range.start >= oldEnd) {
        retained.add((start: range.start + shift, end: range.end + shift));
      }
      // 跨授权边界的修改不继承被覆盖区间的权限。
    }
    return _withTextAndRanges(value, List.unmodifiable(retained));
  }

  ChatReply _withTextAndRanges(
    String value,
    List<ReplyVariableReleaseRange> ranges,
  ) => ChatReply(
    text: value,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
    variableReleaseRanges: ranges,
  );

  ChatReply withRouting(ChatTurnRouting? value) => ChatReply(
    text: text,
    status: status,
    failure: failure,
    routing: value,
    resourcePins: resourcePins,
    sampling: sampling,
    variableReleaseRanges: variableReleaseRanges,
  );

  ChatReply withReply({
    required String text,
    required ChatTurnStatus status,
    ChatFailureKind? failure,
  }) => ChatReply(
    text: text,
    status: status,
    failure: failure,
    routing: routing,
    resourcePins: resourcePins,
    sampling: sampling,
    variableReleaseRanges: variableReleaseRanges,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatReply &&
      other.text == text &&
      other.status == status &&
      other.failure == failure &&
      other.routing == routing &&
      other.sampling == sampling &&
      _sameItems(other.variableReleaseRanges, variableReleaseRanges) &&
      _sameItems(other.resourcePins, resourcePins);

  @override
  int get hashCode => Object.hash(
    text,
    status,
    failure,
    routing,
    sampling,
    Object.hashAll(variableReleaseRanges),
    resourcePins == null ? null : Object.hashAll(resourcePins!),
  );

  static bool _sameItems<T>(List<T>? a, List<T>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() => 'ChatReply(${status.name}, <redacted>)';
}
