// 校验新会话开场候选的有界来源映射，区分原卡文本与只执行一次正则后的正文。
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../models/chat_message_part.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_opaque_data.dart';

/// v17 already persists opaque chat metadata. This explicit versioned record
/// identifies greeting slots only; it conveys no script or reply-variable authorization.
abstract final class ChatOpeningOrigin {
  static const metadataKey = 'nyxOpeningOrigin';
  static const version = 1;

  static Map<String, Object?> create(
    CharacterCard character,
    String messageId,
  ) {
    final sources = [character.openingMessage, ...character.alternateGreetings];
    if (sources.isEmpty ||
        sources.length > ChatMessageRecord.maxSwipes ||
        sources.any((text) => text.length > ChatMessageLimits.opening)) {
      throw const FormatException('Opening origin exceeds supported bounds');
    }
    return ChatOpaqueData.freeze({
      'version': version,
      'characterId': character.id,
      'messageId': messageId,
      'sources': sources,
    });
  }

  /// 来源元数据记录正则处理后的候选；旧会话补齐的原文候选可直接按完整文本核对。
  static ChatMessageRecord? resolve(
    ChatMessageStream? stream,
    CharacterCard card,
  ) {
    if (stream == null) return null;
    final raw = stream.chatMetadata[metadataKey];
    if (raw == null) {
      final opening = stream.opening;
      final expected = [card.openingMessage, ...card.alternateGreetings];
      if (opening == null || opening.swipes.length != expected.length) {
        return null;
      }
      for (var i = 0; i < expected.length; i++) {
        if (opening.swipes[i] != expected[i]) return null;
      }
      return opening;
    }
    if (raw is! Map<String, Object?> ||
        raw.length != 4 ||
        !raw.keys.toSet().containsAll(const {
          'version',
          'characterId',
          'messageId',
          'sources',
        }) ||
        raw['version'] is! int ||
        raw['version'] != version ||
        raw['characterId'] != card.id ||
        raw['messageId'] != stream.openingMessageId) {
      return null;
    }
    final opening = stream.opening;
    final sources = raw['sources'];
    if (opening == null ||
        sources is! List ||
        sources.isEmpty ||
        sources.length > ChatMessageRecord.maxSwipes ||
        sources.length != opening.swipes.length) {
      return null;
    }
    final expected = [card.openingMessage, ...card.alternateGreetings];
    if (expected.length != sources.length) return null;
    for (var i = 0; i < sources.length; i++) {
      final text = sources[i];
      if (text is! String ||
          text.length > ChatMessageLimits.opening ||
          text != expected[i] ||
          opening.swipes[i].length > ChatMessageLimits.opening) {
        return null;
      }
    }
    return opening;
  }
}
