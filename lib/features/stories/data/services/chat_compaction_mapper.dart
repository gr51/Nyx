// 编解码会话级上下文自动压缩状态；为空时省略字段以兼容旧存档。
import '../../domain/models/chat_compaction.dart';
import '../../domain/models/chat_session_failure.dart';

abstract final class ChatCompactionMapper {
  static const key = 'compaction';
  static const _keys = {'summary', 'coveredTurnIds', 'lastTokenCount'};

  static Map<String, Object?>? encode(ChatCompaction value) {
    if (!value.isValid) _invalid();
    if (value.isEmpty) return null;
    return {
      'summary': value.summary,
      'coveredTurnIds': value.coveredTurnIds,
      'lastTokenCount': value.lastTokenCount,
    };
  }

  static ChatCompaction read(Object? value) {
    if (value is! Map<String, Object?> ||
        value.length != _keys.length ||
        !_keys.every(value.containsKey)) {
      _invalid();
    }
    final summary = value['summary'];
    final rawIds = value['coveredTurnIds'];
    final lastTokenCount = value['lastTokenCount'];
    if (summary is! String ||
        rawIds is! List<Object?> ||
        (lastTokenCount != null && lastTokenCount is! int)) {
      _invalid();
    }
    final ids = <String>[];
    for (final item in rawIds) {
      if (item is! String || item.isEmpty) _invalid();
      ids.add(item);
    }
    final result = ChatCompaction(
      summary: summary,
      coveredTurnIds: List<String>.unmodifiable(ids),
      lastTokenCount: lastTokenCount as int?,
    );
    if (!result.isValid || result.isEmpty) _invalid();
    return result;
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
