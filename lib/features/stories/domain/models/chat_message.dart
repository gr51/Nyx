// 定义与提供方无关的角色和消息正文，用于构建真实生成历史。
import 'chat_image_attachment.dart';

/// The small, provider-neutral message shape sent to a chat completion API.
///
/// This type deliberately lives in the domain layer so the presentation layer
/// never has to reconstruct request history from rendered widgets.
final class ChatMessage {
  const ChatMessage({required this.role, required this.content, this.images = const []});

  final ChatMessageRole role;
  final String content;
  final List<ChatImageAttachment> images;

  Object get openAiContent => images.isEmpty ? content : [
    if (content.isNotEmpty) {'type': 'text', 'text': content},
    for (final image in images) {'type': 'image_url',
      'image_url': {'url': image.dataUrl, 'detail': 'high'}},
  ];

  @override
  String toString() => 'ChatMessage(${role.name}, <redacted>)';
}

enum ChatMessageRole {
  system('system'),
  user('user'),
  assistant('assistant');

  const ChatMessageRole(this.value);

  final String value;
}
