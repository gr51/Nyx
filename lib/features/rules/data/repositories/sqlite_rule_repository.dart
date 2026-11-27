// 基于 SqliteDocumentStore 实现会话规则包的 CAS 持久化与变更广播。
import 'dart:async';

import 'package:nyx/core/storage/sqlite_document_store.dart';

import '../../domain/models/rule_definition.dart';
import '../../domain/repositories/rule_repository.dart';
import '../mappers/rule_pack_codec.dart';

/// 使用 `rules_v1` 命名空间持久化会话规则包的仓库实现。
final class SqliteRuleRepository implements RuleRepository {
  SqliteRuleRepository({required SqliteDocumentStore store}) : _store = store;

  static const String namespace = 'rules_v1';

  final SqliteDocumentStore _store;
  final _changes = StreamController<(String, StoredRulePack)>.broadcast();
  bool _disposed = false;

  String _keyFor(String sessionId) {
    if (_disposed) throw StateError('规则仓库已关闭');
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId');
    }
    return 'session_$sessionId';
  }

  @override
  Future<StoredRulePack?> loadPack(String sessionId) async {
    final record = await _store.read(namespace, _keyFor(sessionId));
    if (record == null) return null;
    final pack = RulePackCodec.fromJson(record.document).frozenCopy();
    pack.validate();
    return StoredRulePack(pack: pack, revision: record.revision);
  }

  @override
  Future<int> savePack(
    String sessionId,
    RulePack pack, {
    int? expectedRevision,
  }) async {
    final key = _keyFor(sessionId);
    final snapshot = pack.frozenCopy();
    snapshot.validate();
    final revision = await _store.write(
      namespace: namespace,
      key: key,
      document: RulePackCodec.toJson(snapshot),
      expectedRevision: expectedRevision,
    );
    if (!_disposed) {
      _changes.add((
        sessionId,
        StoredRulePack(pack: snapshot, revision: revision),
      ));
    }
    return revision;
  }

  @override
  Stream<StoredRulePack> watchChanges(String sessionId) {
    _keyFor(sessionId);
    return _changes.stream
        .where((change) => change.$1 == sessionId)
        .map((change) => change.$2);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _changes.close();
  }
}
