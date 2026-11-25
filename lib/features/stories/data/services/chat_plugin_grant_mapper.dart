// 严格编解码会话的精确插件摘要授权，旧短语选择不进入此结构。
import '../../domain/models/chat_plugin_grant.dart';

abstract final class ChatPluginGrantMapper {
  static List<Map<String, Object?>> encode(Iterable<ChatPluginGrant> values) =>
      [
        for (final value in ChatPluginGrant.validated(values))
          {
            'id': value.id,
            'digest': value.digest,
            'capabilities': value.capabilities.toList()..sort(),
          },
      ];

  static List<ChatPluginGrant> decode(Object? value) {
    if (value is! List || value.length > ChatPluginGrant.maxPerSession) {
      _invalid();
    }
    final grants = <ChatPluginGrant>[];
    for (final raw in value) {
      if (raw is! Map<String, Object?> ||
          raw.length != 3 ||
          !raw.containsKey('id') ||
          !raw.containsKey('digest') ||
          !raw.containsKey('capabilities')) {
        _invalid();
      }
      final id = raw['id'],
          digest = raw['digest'],
          capabilities = raw['capabilities'];
      if (id is! String ||
          digest is! String ||
          capabilities is! List ||
          capabilities.length > ChatPluginGrant.supportedCapabilities.length ||
          capabilities.any((capability) => capability is! String)) {
        _invalid();
      }
      grants.add(
        ChatPluginGrant(
          id: id,
          digest: digest,
          capabilities: capabilities.cast<String>(),
        ),
      );
    }
    return ChatPluginGrant.validated(grants);
  }

  static Never _invalid() =>
      throw const FormatException('Invalid session plugin grants');
}
