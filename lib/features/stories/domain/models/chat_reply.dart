// 保存替代回复的正文、生成状态、冻结配置及宿主授权的 MVU 正文区间。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

enum ChatTurnStatus { generating, complete, failed, stopped, truncated }

typedef ChatMvuRange = ({int start, int end});

final class ChatReply {
  /// [resourcePins] and [mvuRanges] are immutable lists shared by copies.
  const ChatReply({
    this.text = '',
    this.status = ChatTurnStatus.generating,
    this.failure,
    this.routing,
    this.resourcePins,
    this.sampling,
    this.mvuRanges = const [],
  });

  static const maxMvuRanges = 16;

  final String text;
  final ChatTurnStatus status;
  final ChatFailureKind? failure;
  final ChatTurnRouting? routing;
  final List<ChatResourcePin>? resourcePins;
  final SamplingParameters? sampling;

  /// 左闭右开的 UTF-16 区间，按正文顺序排列。每段独立重放，不拼接跨段指令。
  final List<ChatMvuRange> mvuRanges;

  /// 用于移除或还原链接正文，不能修改授权区间。
  ChatReply withText(String value) => _withTextAndRanges(value, mvuRanges);

  ChatReply withMvuRanges(Iterable<ChatMvuRange> value) =>
      _withTextAndRanges(text, List.unmodifiable(value));

  /// 未改变的片段随正文迁移；只允许在一个已授权、完整的片段内修改指令。
  ChatReply withEditedText(String value) {
    if (value == text || mvuRanges.isEmpty) return withText(value);
    var prefix = 0;
    while (prefix < text.length && prefix < value.length &&
        text.codeUnitAt(prefix) == value.codeUnitAt(prefix)) {
      prefix++;
    }
    var oldEnd = text.length;
    var newEnd = value.length;
    while (oldEnd > prefix && newEnd > prefix &&
        text.codeUnitAt(oldEnd - 1) == value.codeUnitAt(newEnd - 1)) {
      oldEnd--;
      newEnd--;
    }
    final shift = newEnd - oldEnd;
    final retained = <ChatMvuRange>[];
    for (final range in mvuRanges) {
      if (status == ChatTurnStatus.complete &&
          range.start <= prefix && oldEnd <= range.end &&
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

  ChatReply _withTextAndRanges(String value, List<ChatMvuRange> ranges) =>
      ChatReply(
        text: value,
        status: status,
        failure: failure,
        routing: routing,
        resourcePins: resourcePins,
        sampling: sampling,
        mvuRanges: ranges,
      );

  ChatReply withRouting(ChatTurnRouting? value) => ChatReply(
    text: text,
    status: status,
    failure: failure,
    routing: value,
    resourcePins: resourcePins,
    sampling: sampling,
    mvuRanges: mvuRanges,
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
    mvuRanges: mvuRanges,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatReply &&
      other.text == text &&
      other.status == status &&
      other.failure == failure &&
      other.routing == routing &&
      other.sampling == sampling &&
      _sameItems(other.mvuRanges, mvuRanges) &&
      _sameItems(other.resourcePins, resourcePins);

  @override
  int get hashCode => Object.hash(
    text,
    status,
    failure,
    routing,
    sampling,
    Object.hashAll(mvuRanges),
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
