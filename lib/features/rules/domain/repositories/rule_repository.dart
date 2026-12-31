// 定义会话级规则包的持久化仓库接口与变更事件。
import '../models/rule_definition.dart';

/// 已持久化的规则包快照及其修订号。
final class StoredRulePack {
  const StoredRulePack({required this.pack, required this.revision});

  final RulePack pack;
  final int revision;
}

/// 规则包持久化仓库抽象接口。
abstract interface class RuleRepository {
  Future<StoredRulePack?> loadPack(String sessionId);

  /// 仅在修订号匹配时提交整个规则包。null 表示只允许新建。
  /// 出错时保留上次提交，不发出变更事件。
  Future<int> savePack(
    String sessionId,
    RulePack pack, {
    int? expectedRevision,
  });

  /// 订阅此仓库实例后续提交的会话变更；不重放初始快照。
  Stream<StoredRulePack> watchChanges(String sessionId);
}
