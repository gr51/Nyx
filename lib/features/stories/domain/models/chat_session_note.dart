// 定义当前会话的作者备注及有界的注入位置。
import 'package:nyx/domain/models/prompt_role.dart';

final class ChatSessionNote {
  const ChatSessionNote({
    this.enabled = false,
    this.text = '',
    this.depth = 4,
    this.role = PromptRole.system,
  });

  static const maxTextLength = 4096;
  static const maxDepth = 999;
  final bool enabled;
  final String text;
  final int depth;
  final PromptRole role;

  bool get valid => text.length <= maxTextLength && !text.contains('\u0000') &&
      depth >= 0 && depth <= maxDepth;

  @override
  bool operator ==(Object other) => other is ChatSessionNote &&
      enabled == other.enabled && text == other.text && depth == other.depth &&
      role == other.role;

  @override
  int get hashCode => Object.hash(enabled, text, depth, role);
}
