// 定义按会话、插件包摘要隔离的私有字符串状态仓库及有界键空间。
final class PluginStateScope {
  PluginStateScope({
    required this.sessionId,
    required this.pluginId,
    required this.digest,
  }) {
    if (_session.stringMatch(sessionId) != sessionId ||
        _plugin.stringMatch(pluginId) != pluginId ||
        _digest.stringMatch(digest) != digest ||
        _reserved.hasMatch(pluginId)) {
      throw const FormatException('Invalid plugin state scope');
    }
  }
  static final _session = RegExp(r'^session-[a-z0-9-]{1,96}$');
  static final _plugin = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static final _reserved = RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$');
  final String sessionId, pluginId, digest;
}

enum PluginStateIssue { unavailable, corrupt, limit, stale }

final class PluginStateException implements Exception {
  const PluginStateException(this.issue);
  final PluginStateIssue issue;
}

abstract interface class PluginSessionStateRepository {
  Future<Map<String, String>> read(PluginStateScope scope);
  Future<String?> get(PluginStateScope scope, String key);

  /// 发出原子发布请求前检查租约；已经发出的文件系统操作不因随后撤权而取消。
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  });
}
