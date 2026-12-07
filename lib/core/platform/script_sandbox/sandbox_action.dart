// 描述静态卡片的点击提案及其来源文档，不携带会话写权限或模型设置。
import 'sandbox_projection.dart';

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

enum SandboxActionKind { reply, continueReply }

final class SandboxAction {
  const SandboxAction({
    required this.frame,
    required this.kind,
    this.text,
  });

  /// 只解析提案内容并绑定已发送的真实帧；不代替宿主的会话、就绪和版本校验。
  /// 保留直接回复的空白；点击属性只在宿主提供解析器时解析。
  static SandboxAction? tryFromPlatform(
    Object? value, {
    required Iterable<SandboxFrame> frames,
    String? Function(String)? resolveStaticClickHandler,
  }) {
    if (value is! Map<Object?, Object?>) return null;
    final platformKind = value['kind'];
    final kind = switch (platformKind) {
      'reply' || 'clickHandler' => SandboxActionKind.reply,
      'continue' => SandboxActionKind.continueReply,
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
      if (kind == SandboxActionKind.reply
          ? text is! String ||
                text.trim().isEmpty ||
                text.length > compatibilityReplyTextLimit ||
                text.contains('\u0000')
          : text != null) {
        return null;
      }
      return SandboxAction(
        frame: frame,
        kind: kind,
        text: text as String?,
      );
    }
    return null;
  }

  final SandboxFrame frame;
  final SandboxActionKind kind;
  final String? text;
}
