// 将 Drift 后台 SQLite 文档存储接入可替换的数据库驱动端口。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'database_driver_port.dart';
import 'drift_document_store.dart';
import 'sqlite_document_store.dart';
import 'sqlite_driver_store.dart';
import 'sqlite_snapshot_capability.dart';

final class DriftDatabaseDriver
    implements DatabaseDriverPort, SqliteSnapshotCapability {
  const DriftDatabaseDriver({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() documentsDirectory;

  @override
  SqliteSnapshotCapability get snapshotCapability => this;

  @override
  SqliteDriverStore openDocumentStore() => DriftDocumentStore(
    documentsDirectory: documentsDirectory,
  );

  @override
  Future<String?> exportSnapshot(
    String privateStagingRootPath, {
    required SqliteDriverStore source,
  }) async {
    if (source is! DriftDocumentStore) {
      throw ArgumentError('Snapshot source must use the Drift driver');
    }
    final snapshot = await source.exportSnapshot(
      Directory(privateStagingRootPath),
    );
    return snapshot?.path;
  }

  @override
  SqliteNamespaceStore openSnapshot(String snapshotPath) =>
      DriftDocumentStore.snapshot(File(snapshotPath));
}
