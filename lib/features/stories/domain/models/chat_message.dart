// 定义与提供方无关的角色和消息正文，用于构建真实生成历史。
import 'chat_image_attachment.dart';

/// The small, provider-neutral message shape sent to a chat completion API.
///
/// This type deliberately lives in the domain layer so the presentation layer
/// never has to reconstruct request history from rendered widgets.
final class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.content,
    this.images = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.providerParts = const [],
    this.sourceMessageId,
  });

  final ChatMessageRole role;
  final String content;
  final List<ChatImageAttachment> images;

  /// Request-only tool history. Tool results use a user role internally and
  /// [toolCallId] on the wire; these fields are not persisted as chat messages.
  final List<Map<String, Object?>> toolCalls;
  final String? toolCallId;
  final String? toolName;

  /// Gemini parts must round-trip opaque thought signatures without displaying
  /// them or trying to reconstruct their association with a function call.
  final List<Map<String, Object?>> providerParts;

  /// 指向规范消息流中原始记录 ID，仅用于请求装配期定位来源，不进入网络传输或存储。
  final String? sourceMessageId;

  Map<String, Object?> get openAiMessage => {
    'role': toolCallId == null ? role.value : 'tool',
    'content': openAiContent,
    if (toolCalls.isNotEmpty) 'tool_calls': toolCalls,
    if (toolCallId != null) 'tool_call_id': toolCallId,
    if (toolName != null) 'name': toolName,
  };

  Object get openAiContent => images.isEmpty
      ? content
      : [
          if (content.isNotEmpty) {'type': 'text', 'text': content},
          for (final image in images)
            {
              'type': 'image_url',
              'image_url': {'url': image.dataUrl, 'detail': 'high'},
            },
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
