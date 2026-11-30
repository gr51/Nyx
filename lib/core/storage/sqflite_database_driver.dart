// 将 Android sqflite 数据库接入文档存储端口，供备份按命名空间读取。
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'database_driver_port.dart';
import 'sqflite_document_store.dart';
import 'sqlite_document_schema.dart';
import 'sqlite_document_store.dart';

final class SqfliteDatabaseDriver implements DatabaseDriverPort {
  const SqfliteDatabaseDriver({
    this.documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() documentsDirectory;

  @override
  SqliteNamespaceStore openDocumentStore() => SqfliteDocumentStore(
    documentsDirectory: documentsDirectory,
    fileName: sqliteDocumentFileName,
    singleInstance: false,
  );
}
