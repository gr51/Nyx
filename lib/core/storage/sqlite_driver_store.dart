// 组合驱动连接所需的命名空间、授权写入、原子批次和限时关闭能力。
import 'sqlite_document_batch.dart';
import 'sqlite_document_store.dart';

abstract interface class SqliteDriverStore
    implements
        SqliteNamespaceStore,
        SqliteGuardedDocumentStore,
        SqliteAtomicBatchStore {
  Future<void> closeWithTimeout(Duration timeout);
}
