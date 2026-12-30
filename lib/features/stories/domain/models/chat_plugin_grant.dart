// 记录当前会话对精确插件包摘要的显式能力授权，不包含脚本或共享安装权限。
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';

final class ChatPluginGrant {
  ChatPluginGrant({
    required this.id,
    required this.digest,
    required Iterable<String> capabilities,
  }) : capabilities = Set.unmodifiable(capabilities) {
    if (!validId(id) ||
        !validDigest(digest) ||
        this.capabilities.length != capabilities.length ||
        !this.capabilities.every(supportedCapabilities.contains)) {
      throw const FormatException('Invalid session plugin grant');
    }
  }

  static final _idPattern = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  static final _reservedPattern = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  );
  // 当前会话允许授权公开 SDK 的全部能力；card.rules 是内置卡运行时的领域能力。
  static final supportedCapabilities = <String>{
    ...PluginCapability.values.map((capability) => capability.id),
    'card.rules',
  };
  static bool validId(String value) =>
      _idPattern.stringMatch(value) == value &&
      !_reservedPattern.hasMatch(value);
  static bool validDigest(String value) =>
      _digestPattern.stringMatch(value) == value;
  static const maxPerSession = 16;

  static List<ChatPluginGrant> validated(Iterable<ChatPluginGrant> values) {
    final result = List<ChatPluginGrant>.unmodifiable(values);
    if (result.length > maxPerSession ||
        result.map((value) => value.id).toSet().length != result.length) {
      throw const FormatException('Invalid session plugin grants');
    }
    return result;
  }

  final String id;
  final String digest;
  final Set<String> capabilities;

  /// 是否属于角色卡内嵌规则或原生卡脚本的逐会话授权，不依赖已安装插件包。
  bool get isNativeCardGrant =>
      id == 'nyx-card-rules' || id.startsWith('nyx-card-script-');

  @override
  bool operator ==(Object other) =>
      other is ChatPluginGrant &&
      other.id == id &&
      other.digest == digest &&
      other.capabilities.length == capabilities.length &&
      other.capabilities.containsAll(capabilities);
  @override
  int get hashCode {
    final ordered = capabilities.toList()..sort();
    return Object.hash(id, digest, Object.hashAll(ordered));
  }

  @override
  String toString() => 'ChatPluginGrant($id, <digest>, <capabilities>)';
}
