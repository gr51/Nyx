// 定义私有 JPEG 附件引用与受限元数据；二进制仅在传输时加载，不进入消息扩展数据。
final class ChatImageAttachment {
  const ChatImageAttachment({
    required this.url,
    required this.width,
    required this.height,
    required this.byteLength,
    this.base64,
  });

  final String url;
  final int width;
  final int height;
  final int byteLength;

  /// 仅请求副本持有；禁止序列化到会话或日志。
  final String? base64;
  int get base64Length => ((byteLength + 2) ~/ 3) * 4;
  String get dataUrl {
    final data = base64;
    if (data == null) throw StateError('Image data has not been loaded');
    return 'data:image/jpeg;base64,$data';
  }

  static const maxPerMessage = 4;
  static const maxSourceBytes = 20 * 1024 * 1024;
  static const maxJpegBytes = 768 * 1024;
  static final _localUrl = RegExp(r'^chat-media/[a-f0-9]{64}\.jpg$');

  bool get isValid => _localUrl.hasMatch(url) && width > 0 && height > 0 &&
      width <= 1568 && height <= 1568 && byteLength > 0 && byteLength <= maxJpegBytes;

  Map<String, Object?> get metadata => {
    'type': 'image', 'url': url, 'mime_type': 'image/jpeg',
    'width': width, 'height': height, 'bytes': byteLength,
  };

  static List<ChatImageAttachment> fromExtra(Map<String, Object?> extra) {
    final media = extra['media'];
    if (media is! List || media.length > maxPerMessage) return const [];
    final images = <ChatImageAttachment>[];
    for (final item in media) {
      if (item is! Map || item['type'] != 'image' ||
          item['url'] is! String || item['width'] is! int ||
          item['height'] is! int || item['bytes'] is! int ||
          item['mime_type'] != 'image/jpeg') {
        continue;
      }
      final image = ChatImageAttachment(url: item['url'] as String,
        width: item['width'] as int, height: item['height'] as int,
        byteLength: item['bytes'] as int);
      if (image.isValid) images.add(image);
    }
    return List.unmodifiable(images);
  }

  @override
  String toString() => 'ChatImageAttachment(<redacted>)';
}
