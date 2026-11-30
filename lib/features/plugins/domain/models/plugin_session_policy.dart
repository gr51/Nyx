// 定义可信会话设置中的插件模型调用档位及其持久值。
enum PluginGenerationMode {
  trusted('trusted'),
  confirmEachCall('confirmEachCall'),
  disabled('disabled');

  const PluginGenerationMode(this.storageValue);

  final String storageValue;
}

/// 会话 owner 缓存同一个快照，策略发布、撤销或恢复时更换实例。
/// 实例身份用于使旧调用失效，包括先切换档位再恢复原档位的情况。
final class PluginSessionPolicy {
  PluginSessionPolicy({
    required this.sessionId,
    this.generationMode = PluginGenerationMode.confirmEachCall,
  }) : _identity = Object() {
    if (sessionId.trim().isEmpty) throw ArgumentError('插件策略缺少会话身份');
  }

  /// 仅从宿主的会话设置读取。旧存档缺省时保留逐次确认，未知值禁用。
  factory PluginSessionPolicy.fromStoredGenerationMode({
    required String sessionId,
    required Object? value,
  }) => PluginSessionPolicy(
    sessionId: sessionId,
    generationMode: switch (value) {
      'trusted' => PluginGenerationMode.trusted,
      null || 'confirmEachCall' => PluginGenerationMode.confirmEachCall,
      _ => PluginGenerationMode.disabled,
    },
  );

  final String sessionId;
  final PluginGenerationMode generationMode;
  final Object _identity;

  /// 同一快照允许调用者重复读取；重新发布的快照使旧调用失效。
  bool sameSnapshot(PluginSessionPolicy other) =>
      identical(_identity, other._identity);
}
