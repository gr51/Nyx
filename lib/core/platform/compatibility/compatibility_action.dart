// 描述静态卡片的点击提案及其来源文档，不携带会话写权限或模型设置。
import 'compatibility_projection.dart';

const compatibilityReplyTextLimit = 2048;

enum CompatibilityActionKind { reply, continueReply }

final class CompatibilityAction {
  const CompatibilityAction({
    required this.frame,
    required this.kind,
    this.text,
  });

  /// 只解析提案内容并绑定已发送的真实帧；不代替宿主的会话、就绪和版本校验。
  /// 保留原始回复空白；未知字段不影响既有协议，非法提案静默丢弃。
  static CompatibilityAction? tryFromPlatform(
    Object? value, {
    required Iterable<CompatibilityFrame> frames,
  }) {
    if (value is! Map<Object?, Object?>) return null;
    final kind = switch (value['kind']) {
      'reply' => CompatibilityActionKind.reply,
      'continue' => CompatibilityActionKind.continueReply,
      _ => null,
    };
    final text = value['text'];
    if (kind == null ||
        (kind == CompatibilityActionKind.reply
            ? text is! String ||
                  text.trim().isEmpty ||
                  text.length > compatibilityReplyTextLimit ||
                  text.contains('\u0000')
            : text != null)) {
      return null;
    }
    final id = value['id'];
    for (final frame in frames) {
      if (frame.messageId == id) {
        return CompatibilityAction(
          frame: frame,
          kind: kind,
          text: text is String ? text : null,
        );
      }
    }
    return null;
  }

  final CompatibilityFrame frame;
  final CompatibilityActionKind kind;
  final String? text;
}
