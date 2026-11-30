// 将 Drift 后台 SQLite 文档存储接入可替换的数据库驱动端口。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'database_driver_port.dart';
import 'drift_document_store.dart';
import 'sqlite_document_store.dart';
import 'sqlite_snapshot_capability.dart';

final class DriftDatabaseDriver
    implements DatabaseDriverPort, SqliteSnapshotCapability {
  const DriftDatabaseDriver({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() documentsDirectory;

  @override
  SqliteNamespaceStore openDocumentStore() => DriftDocumentStore(
    documentsDirectory: documentsDirectory,
  );

  @override
  Future<File?> exportSnapshot(
    Directory privateStagingRoot, {
    required SqliteNamespaceStore source,
  }) {
    if (source is! DriftDocumentStore) {
      throw ArgumentError('Snapshot source must use the Drift driver');
    }
    return source.exportSnapshot(privateStagingRoot);
  }

  @override
  SqliteNamespaceStore openSnapshot(File snapshot) =>
      DriftDocumentStore.snapshot(snapshot);
}
