// 定义当前数组位置的消息查询、负索引和闭区间，不向调用者暴露稳定身份。
import '../../models/chat_message.dart';
import '../../models/chat_message_record.dart';
import '../../models/chat_message_stream.dart';
import 'message_api_failure.dart';
import 'message_api_view_source.dart';

enum MessageApiHideState { all, hidden, unhidden }

final class MessageApiRange {
  const MessageApiRange.all() : this.between(null, null);
  const MessageApiRange.single(int? index, {bool last = false})
    : start = index, end = index, startIsLast = last, endIsLast = last, single = true;
  const MessageApiRange.between(this.start, this.end, {
    this.startIsLast = false, this.endIsLast = false,
  }) : single = false;

  static const lastMessageIdMacro = '{{lastMessageId}}';

  final int? start;
  final int? end;
  final bool startIsLast;
  final bool endIsLast;
  final bool single;

  static int resolve(int index, int length) => index < 0 ? length + index : index;

  List<int> indices(int length) {
    if (length == 0) {
      return const [];
    }
    final first = startIsLast ? length - 1 : start == null ? 0 : resolve(start!, length);
    final last = endIsLast || end == null ? length - 1 : resolve(end!, length);
    if (single) {
      return first < 0 || first >= length ? const [] : [first];
    }
    final lower = first < 0 ? 0 : first;
    final upper = last >= length ? length - 1 : last;
    return [for (var index = lower; index <= upper; index++) index];
  }
}

final class MessageApiQuery {
  const MessageApiQuery({
    this.range = const MessageApiRange.all(),
    this.role,
    this.hideState = MessageApiHideState.all,
    this.includeSwipes = false,
    this.stableId,
  });

  final MessageApiRange range;
  final ChatMessageRole? role;
  final MessageApiHideState hideState;
  final bool includeSwipes;
  /// 原生调用者可绑定稳定身份；兼容协议的数组范围仍保持原语义。
  final String? stableId;

  Iterable<({int messageId, ChatMessageRecord record, MessageApiViewMetadata metadata})>
      select(ChatMessageStream stream, MessageApiViewSource source) sync* {
    // Empty/out-of-range queries also require the complete public source.
    source.check(stream);
    for (final index in range.indices(stream.messages.length)) {
      final record = stream.messages[index];
      final metadata = source.forRecord(record);
      if (_matches(record, metadata)) {
        yield (messageId: index, record: record, metadata: metadata);
      }
    }
  }

  bool _matches(ChatMessageRecord message, MessageApiViewMetadata metadata) =>
      (stableId == null || message.id == stableId) &&
      (role == null || metadata.publicRole(message) == role) &&
      (switch (hideState) {
        MessageApiHideState.all => true,
        MessageApiHideState.hidden => message.hidden,
        MessageApiHideState.unhidden => !message.hidden,
      });
}

int messageApiIndex(int index, int length, {bool allowEnd = false}) {
  final resolved = MessageApiRange.resolve(index, length);
  if (resolved < 0 || resolved >= length + (allowEnd ? 1 : 0)) {
    messageApiFail(MessageApiError.stale);
  }
  return resolved;
}
