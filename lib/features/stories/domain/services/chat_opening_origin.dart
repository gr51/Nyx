// 校验新会话开场候选的来源摘要，区分原卡文本与只执行一次正则后的正文。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_opaque_data.dart';

/// v17 already persists opaque chat metadata. This explicit versioned record
/// identifies greeting slots only; it conveys no script or reply-variable authorization.
abstract final class ChatOpeningOrigin {
  static const metadataKey = 'nyxOpeningOrigin';
  static const version = 2;

  static Map<String, Object?> create(
    CharacterCard character,
    String messageId,
  ) => ChatOpaqueData.freeze({
    'version': version,
    'messageId': messageId,
    // 正文始终保留在冻结角色和消息候选中；来源只需摘要，不能占用插件数据配额。
    'sourceHash': _sourceHash(character),
  });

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
        raw['messageId'] != stream.openingMessageId) {
      return null;
    }
    final opening = stream.opening;
    if (opening == null) return null;
    if (raw['version'] == version) {
      if (raw.length != 3 ||
          !raw.keys.toSet().containsAll(const {
            'version',
            'messageId',
            'sourceHash',
          }) ||
          raw['sourceHash'] != _sourceHash(card) ||
          opening.swipes.length != card.alternateGreetings.length + 1) {
        return null;
      }
      return opening;
    }
    // v1 全文来源按原文继续读取；不改写已保存的候选或丢弃旧来源。
    if (raw['version'] != 1 ||
        raw.length != 4 ||
        !raw.keys.toSet().containsAll(const {
          'version',
          'characterId',
          'messageId',
          'sources',
        }) ||
        raw['characterId'] != card.id) {
      return null;
    }
    final sources = raw['sources'];
    if (sources is! List ||
        sources.isEmpty ||
        sources.length != opening.swipes.length) {
      return null;
    }
    final expected = [card.openingMessage, ...card.alternateGreetings];
    if (expected.length != sources.length) return null;
    for (var i = 0; i < sources.length; i++) {
      if (sources[i] is! String || sources[i] != expected[i]) return null;
    }
    return opening;
  }

  static String _sourceHash(CharacterCard card) {
    final output = _OpeningHashSink();
    final input = sha256.startChunkedConversion(output);
    final encoder = JsonUtf8Encoder().startChunkedConversion(input);
    encoder.add([card.id, card.openingMessage, ...card.alternateGreetings]);
    encoder.close();
    return output.value.toString();
  }
}

final class _OpeningHashSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
