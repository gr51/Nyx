// 定义 SQLite 驱动可选的整库快照导出与打开能力。
import 'dart:io';

import 'sqlite_document_store.dart';
import 'sqlite_driver_store.dart';

abstract interface class SqliteSnapshotCapability {
  /// 在应用独占的本地目录内导出包含已提交 WAL 数据的独立快照。
  /// [source] 必须是本能力对应驱动实现创建的活动存储，由调用方负责关闭；导出不会另开活动库连接。
  /// 活动库不存在时返回 null；调用方负责清理返回文件所在的临时子目录。
  Future<File?> exportSnapshot(
    Directory privateStagingRoot, {
    required SqliteDriverStore source,
  });

  /// 以只读模式打开快照；调用方须在删除快照目录前关闭存储。
  SqliteNamespaceStore openSnapshot(File snapshot);
}
