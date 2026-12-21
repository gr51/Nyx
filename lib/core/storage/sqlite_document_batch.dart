// 定义跨命名空间 SQLite 文档原子批次的纯 Dart 端口与值类型。
import 'sqlite_document_store.dart';

/// 一个文档键及其 CAS 期待修订号；null 表示键必须不存在。
final class SqliteDocumentExpectation {
  const SqliteDocumentExpectation({
    required this.namespace,
    required this.key,
    required this.revision,
  });

  final String namespace;
  final String key;
  final int? revision;
}

/// 仅携带命名空间和键的文档定位值类型。
final class SqliteDocumentKey {
  const SqliteDocumentKey({required this.namespace, required this.key});

  final String namespace;
  final String key;
}

/// 在一个数据库事务内跨命名空间执行文档 CAS、批量写入和删除。
abstract interface class SqliteAtomicBatchStore {
  /// 每个变更键必须有唯一期待值；只读期待值也参与事务校验。
  /// 写入须携带下一修订号（新建为 1）；删除期望不存在的键是空操作。
  /// 期待值不匹配时抛出 [SqliteStoreException]，分类为 [SqliteStoreIssue.conflict]。
  /// [canPublish] 在校验后、写入前以及最后一次修改后调用；返回 false 时
  /// 抛出 [SqliteDocumentWriteRejected] 并撤销整批变更。
  Future<void> applyDocumentBatch({
    required List<SqliteDocumentExpectation> expected,
    required List<SqliteRecord> upserts,
    required List<SqliteDocumentKey> deletes,
    bool Function()? canPublish,
  });
}
