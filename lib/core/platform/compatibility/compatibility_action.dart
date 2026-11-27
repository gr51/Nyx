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

  final CompatibilityFrame frame;
  final CompatibilityActionKind kind;
  final String? text;
}
