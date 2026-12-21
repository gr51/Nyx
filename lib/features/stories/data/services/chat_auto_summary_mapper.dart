// 严格编解码会话自动摘要设置；默认值不写入，缺省字段读作关闭。
import '../../domain/models/chat_auto_summary.dart';
import '../../domain/models/chat_session_failure.dart';

abstract final class ChatAutoSummaryMapper {
  static const key = 'autoSummary';
  static const _keys = {'interval', 'baseCount', 'lastSummaryCount'};

  /// 默认值返回 null，调用方据此省略字段，旧文档字节保持不变。
  static Map<String, Object?>? encode(ChatAutoSummary value) {
    if (!value.isValid) _invalid();
    if (value.isDefault) return null;
    return {
      'interval': value.interval,
      'baseCount': value.baseCount,
      'lastSummaryCount': value.lastSummaryCount,
    };
  }

  static ChatAutoSummary read(Object? value) {
    if (value is! Map<String, Object?> ||
        value.length != _keys.length ||
        !_keys.every(value.containsKey)) {
      _invalid();
    }
    final interval = value['interval'];
    final base = value['baseCount'];
    final last = value['lastSummaryCount'];
    if (interval is! int ||
        (base != null && base is! int) ||
        (last != null && last is! int)) {
      _invalid();
    }
    final result = ChatAutoSummary(
      interval: interval,
      baseCount: base as int?,
      lastSummaryCount: last as int?,
    );
    if (!result.isValid || result.isDefault) _invalid();
    return result;
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
