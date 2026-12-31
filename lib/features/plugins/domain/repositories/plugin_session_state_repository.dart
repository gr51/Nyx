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
  // 会话 ID 可能来自真实会话或宿主内的短期协调会话；状态文件名随后
  // 使用摘要生成，因此这里只允许安全的不透明标识，不要求固定业务前缀。
  static final _session = RegExp(r'^[a-z][a-z0-9-]{0,96}$');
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

/// 仓库签发的不透明代际令牌，绑定一个私有状态文件及其已读取内容。
/// 令牌只在当前进程有效，仓库淘汰快照后须重新读取。
abstract interface class PluginStateGeneration {}

final class PluginStateSnapshot {
  PluginStateSnapshot({
    required this.generation,
    required Map<String, String> values,
  }) : values = Map.unmodifiable(values);

  final PluginStateGeneration generation;
  final Map<String, String> values;
}

/// 可选的读改写端口；同一文件的成功发布会使先前代际失效。
abstract interface class PluginSessionStateCompareAndSet {
  Future<PluginStateSnapshot> readSnapshot(PluginStateScope scope);

  /// 在最终发布准入点同时复核代际、磁盘原文和租约。
  /// 代际过期抛出 stale；相同值不写盘，但仍须通过代际和租约检查。
  Future<PluginStateSnapshot> compareAndSet(
    PluginStateScope scope,
    String key,
    String value, {
    required PluginStateGeneration expectedGeneration,
    required bool Function() isCurrent,
  });
}

/// 同一发布中补入缺失键，迁移状态和完成标记随同一个快照提交。
abstract interface class PluginSessionStateMergeMissing
    implements PluginSessionStateCompareAndSet {
  Future<PluginStateSnapshot> mergeMissing(
    PluginStateScope scope,
    Map<String, String> values, {
    required PluginStateGeneration expectedGeneration,
    required bool Function() isCurrent,
  });
}

/// 可选批量只读端口；迁移多个历史摘要时一次扫描目录，避免 N 次空文件探测。
abstract interface class PluginSessionStateBatchRead {
  Future<List<Map<String, String>>> readMany(List<PluginStateScope> scopes);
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

  /// 删除一个键；不存在视为已删除。
  Future<void> delete(
    PluginStateScope scope,
    String key, {
    required bool Function() isCurrent,
  });
}
