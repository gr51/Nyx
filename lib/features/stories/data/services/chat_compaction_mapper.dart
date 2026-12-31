// 编解码会话级上下文自动压缩状态；为空时省略字段以兼容旧存档。
import '../../domain/models/chat_compaction.dart';
import '../../domain/models/chat_session_failure.dart';

abstract final class ChatCompactionMapper {
  static const key = 'compaction';
  static const _requiredKeys = {'summary', 'coveredTurnIds', 'lastTokenCount'};
  static const _allowedKeys = {
    'summary',
    'coveredTurnIds',
    'lastTokenCount',
    'volumes',
  };

  static Map<String, Object?>? encode(ChatCompaction value) {
    if (!value.isValid) _invalid();
    if (value.isEmpty) return null;
    return {
      'summary': value.summary,
      'coveredTurnIds': value.coveredTurnIds,
      'lastTokenCount': value.lastTokenCount,
      if (value.volumes.isNotEmpty)
        'volumes': [for (final v in value.volumes) v.toJson()],
    };
  }

  static ChatCompaction read(Object? value) {
    if (value is! Map<String, Object?> ||
        !_requiredKeys.every(value.containsKey) ||
        !value.keys.every(_allowedKeys.contains)) {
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
    final volumes = <StoryVolume>[];
    final rawVolumes = value['volumes'];
    if (rawVolumes != null) {
      if (rawVolumes is! List<Object?>) _invalid();
      for (final item in rawVolumes) {
        if (item is! Map) _invalid();
        final volume = StoryVolume.fromJson(item.cast<String, Object?>());
        if (!volume.isValid) _invalid();
        volumes.add(volume);
      }
    }
    final result = ChatCompaction(
      summary: summary,
      coveredTurnIds: List<String>.unmodifiable(ids),
      lastTokenCount: lastTokenCount as int?,
      volumes: List<StoryVolume>.unmodifiable(volumes),
    );
    if (!result.isValid || result.isEmpty) _invalid();
    return result;
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
