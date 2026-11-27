// 定义会话运行态检查点的原子读写边界和恢复数据。
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';

import '../services/runtime_mode_switcher.dart';

final class SessionRuntimeRecord {
  const SessionRuntimeRecord({
    required this.committed,
    this.prepared,
    this.compatibility,
    this.hasCardScripts = false,
  });

  final RuntimeSwitchState committed;

  /// 目标启动前已保存的检查点，冷启动时以 committed 为准。
  final RuntimeSwitchState? prepared;
  final StCompatRuntimeSnapshot? compatibility;
  final bool hasCardScripts;
}

abstract interface class SessionRuntimeRepository {
  Future<({SessionRuntimeRecord record, int revision})?> load(String sessionId);

  Future<int> save(SessionRuntimeRecord record, {required int? expectedRevision});
}

/// 供不配置本地存储的嵌入宿主使用，仍保持同样的写入顺序与修订检查。
final class InMemorySessionRuntimeRepository implements SessionRuntimeRepository {
  final _rows = <String, ({SessionRuntimeRecord record, int revision})>{};

  @override
  Future<({SessionRuntimeRecord record, int revision})?> load(
    String sessionId,
  ) async => _rows[sessionId];

  @override
  Future<int> save(
    SessionRuntimeRecord record, {
    required int? expectedRevision,
  }) async {
    final id = record.committed.sessionId;
    final revision = _rows[id]?.revision;
    if (revision != expectedRevision) throw StateError('会话运行态已变更');
    final next = (revision ?? 0) + 1;
    _rows[id] = (record: record, revision: next);
    return next;
  }
}
