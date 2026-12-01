// 按传输层 JSON 的实际字符串转义方式保守估算聊天请求字节数。
import 'dart:convert';

import '../models/chat_message.dart';

/// Covers every message object's keys, role, punctuation and list separators.
const chatMessageJsonOverheadBytes = 64;

/// Covers the model id, sampling keys and values, stream framing and margin.
const chatRequestJsonReserveBytes = 4096;

/// Estimates the encoded HTTP JSON size without undercounting escaped UTF-8.
int estimateChatRequestBytes(Iterable<ChatMessage> messages) {
  var bytes = chatRequestJsonReserveBytes;
  for (final message in messages) {
    bytes +=
        chatMessageJsonOverheadBytes + utf8.encode(jsonEncode(message.content)).length;
    for (final image in message.images) {
      // data URI、内容块键和提供方封装；base64 为 ASCII，无额外 UTF-8 膨胀。
      bytes += image.base64Length + 160;
    }
  }
  return bytes;
}
