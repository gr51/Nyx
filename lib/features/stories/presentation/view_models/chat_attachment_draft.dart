// 保存各会话尚未发送的图片附件草稿，负责上限校验、删除和发送成功后的清空。
import '../../domain/models/chat_image_attachment.dart';

/// 附件草稿按会话归属保存；只有调用方确认落盘成功后才会清空对应会话。
final class ChatAttachmentDraft {
  final Map<String, List<ChatImageAttachment>> _bySession = {};

  List<ChatImageAttachment> imagesOf(String? sessionId) =>
      List.unmodifiable(_bySession[sessionId] ?? const []);

  bool add({
    required ChatImageAttachment image,
    required String? sessionId,
    required String expectedSessionId,
    required bool enabled,
  }) {
    final images = _bySession[sessionId] ?? const <ChatImageAttachment>[];
    if (!enabled ||
        sessionId != expectedSessionId ||
        !image.isValid ||
        images.length >= ChatImageAttachment.maxPerMessage) {
      return false;
    }
    _bySession[expectedSessionId] = [...images, image];
    return true;
  }

  bool remove({
    required String? sessionId,
    required bool enabled,
    required int index,
  }) {
    final images = _bySession[sessionId] ?? const <ChatImageAttachment>[];
    if (!enabled || index < 0 || index >= images.length) return false;
    _bySession[sessionId!] = [...images]..removeAt(index);
    return true;
  }

  void clear(String sessionId) => _bySession.remove(sessionId);
}
