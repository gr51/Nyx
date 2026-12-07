// 描述静态卡片的点击提案及其来源文档，不携带会话写权限或模型设置。
import 'compatibility_projection.dart';

const compatibilityReplyTextLimit = 2048;
const _staticClickHandlerLimit = 2304;
final _invalidReplyControl = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

String? compatibilityStaticClickSource(Object? source) =>
    source is String &&
        source.length <= _staticClickHandlerLimit &&
        source.trim().isNotEmpty &&
        !source.contains('\u0000')
    ? source
    : null;

enum CompatibilityActionKind { reply, continueReply }

final class CompatibilityAction {
  const CompatibilityAction({
    required this.frame,
    required this.kind,
    this.text,
  });

  /// 只解析提案内容并绑定已发送的真实帧；不代替宿主的会话、就绪和版本校验。
  /// 保留直接回复的空白；点击属性只在宿主提供解析器时解析。
  static CompatibilityAction? tryFromPlatform(
    Object? value, {
    required Iterable<CompatibilityFrame> frames,
    String? Function(String)? resolveStaticClickHandler,
  }) {
    if (value is! Map<Object?, Object?>) return null;
    final platformKind = value['kind'];
    final kind = switch (platformKind) {
      'reply' || 'clickHandler' => CompatibilityActionKind.reply,
      'continue' => CompatibilityActionKind.continueReply,
      _ => null,
    };
    if (kind == null) return null;
    final id = value['id'];
    for (final frame in frames) {
      if (frame.messageId != id) continue;
      Object? text = value['text'];
      if (platformKind == 'clickHandler') {
        final source = compatibilityStaticClickSource(text);
        if (resolveStaticClickHandler == null || source == null) return null;
        text = resolveStaticClickHandler(source)?.trim();
        if (text is String && _invalidReplyControl.hasMatch(text)) return null;
      }
      if (kind == CompatibilityActionKind.reply
          ? text is! String ||
                text.trim().isEmpty ||
                text.length > compatibilityReplyTextLimit ||
                text.contains('\u0000')
          : text != null) {
        return null;
      }
      return CompatibilityAction(
        frame: frame,
        kind: kind,
        text: text as String?,
      );
    }
    return null;
  }

  final CompatibilityFrame frame;
  final CompatibilityActionKind kind;
  final String? text;
}
