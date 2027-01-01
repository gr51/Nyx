// 抽象图片压缩、私有存储及读取，领域与界面不直接操作文件或平台通道。
import 'dart:typed_data';

import '../models/chat_image_attachment.dart';
import '../models/chat_message.dart';

abstract interface class ChatImageRepository {
  Future<ChatImageAttachment> prepare(Uint8List source);
  Future<Uint8List> read(ChatImageAttachment image);

  /// 压缩整个消息集合，按完整请求的判定回调降质；不能容纳时拒绝发送。
  Future<List<ChatMessage>> fitRequest(List<ChatMessage> messages, {
    required bool Function(List<ChatMessage>) fits,
  });
}
