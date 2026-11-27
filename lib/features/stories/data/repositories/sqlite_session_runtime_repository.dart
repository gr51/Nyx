// 将会话模式检查点与酒馆恢复快照保存到同一条 SQLite 记录。
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';

import '../../domain/repositories/session_runtime_repository.dart';
import '../../domain/services/runtime_mode_switcher.dart';

final class SqliteSessionRuntimeRepository implements SessionRuntimeRepository {
  const SqliteSessionRuntimeRepository(this.store);

  static const namespace = 'session_runtime';
  final SqliteDocumentStore store;

  @override
  Future<({SessionRuntimeRecord record, int revision})?> load(
    String sessionId,
  ) async {
    final row = await store.read(namespace, sessionId);
    if (row == null) return null;
    final json = row.document;
    final version = json['version'];
    if (version != 1 && version != 2) {
      throw const FormatException('不支持的会话运行态版本');
    }
    if (version == 2 && json['hasCardScripts'] is! bool) {
      throw const FormatException('角色卡脚本标记无效');
    }
    final committed = _state(json['committed'], sessionId);
    final prepared = json['prepared'];
    final compatibility = json['compatibility'];
    return (
      record: SessionRuntimeRecord(
        committed: committed,
        prepared: prepared == null ? null : _state(prepared, sessionId),
        compatibility: compatibility == null
            ? null
            : _decodeCompatibility(compatibility, sessionId),
        hasCardScripts: json['hasCardScripts'] == true,
      ),
      revision: row.revision,
    );
  }

  @override
  Future<int> save(
    SessionRuntimeRecord record, {
    required int? expectedRevision,
  }) => store.write(
    namespace: namespace,
    key: record.committed.sessionId,
    expectedRevision: expectedRevision,
    document: {
      'version': 2,
      'committed': record.committed.toJson(),
      'prepared': record.prepared?.toJson(),
      'hasCardScripts': record.hasCardScripts,
      'compatibility': switch (record.compatibility) {
        final snapshot? => {
          'sessionId': snapshot.sessionId,
          'lifecycle': snapshot.lifecycleState.name,
          'route': snapshot.activeRoute,
          'enabled': snapshot.enabledExtensionIds,
          'capturedAt': snapshot.capturedAt.toUtc().toIso8601String(),
          'revision': snapshot.revision,
        },
        null => null,
      },
    },
  );

  static RuntimeSwitchState _state(Object? value, String sessionId) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('会话运行态格式无效');
    }
    final state = RuntimeSwitchState.fromJson(value);
    final checkpoint = state.lastCheckpoint;
    if (state.sessionId != sessionId ||
        (checkpoint != null &&
            (checkpoint.sessionId != sessionId ||
                checkpoint.toMode != state.activeMode ||
                checkpoint.sessionRevision > state.sessionRevision))) {
      throw const FormatException('会话运行态与检查点不匹配');
    }
    return state;
  }

  static StCompatRuntimeSnapshot _decodeCompatibility(
    Object value,
    String sessionId,
  ) {
    if (value is! Map<String, Object?> ||
        value['sessionId'] != sessionId ||
        value['lifecycle'] is! String ||
        value['route'] is! String ||
        value['capturedAt'] is! String ||
        value['revision'] is! int ||
        (value['revision'] as int) < 0 ||
        value['enabled'] is! List ||
        (value['enabled'] as List).any((id) => id is! String)) {
      throw const FormatException('酒馆兼容运行态格式无效');
    }
    return StCompatRuntimeSnapshot(
      sessionId: sessionId,
      lifecycleState: StCompatLifecycleState.values.byName(
        value['lifecycle'] as String,
      ),
      activeRoute: value['route'] as String,
      enabledExtensionIds: (value['enabled'] as List).cast<String>(),
      capturedAt: DateTime.parse(value['capturedAt'] as String).toUtc(),
      revision: value['revision'] as int,
    );
  }
}
