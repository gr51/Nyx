// 定义应用与备份隔离区共同使用的纯 Dart 文档存储打开端口。
import 'sqlite_snapshot_capability.dart';
import 'sqlite_driver_store.dart';

abstract interface class DatabaseDriverPort {
  /// 返回包含事务与命名空间能力的同一文档连接实例。
  SqliteDriverStore openDocumentStore();

  /// 暴露驱动支持的整库快照能力；不支持快照的驱动返回 null。
  SqliteSnapshotCapability? get snapshotCapability;
}
