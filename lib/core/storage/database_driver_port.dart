// 定义应用与备份隔离区共同使用的纯 Dart 文档存储打开端口。
import 'sqlite_document_store.dart';

abstract interface class DatabaseDriverPort {
  /// 返回独立持有连接的文档存储，由调用方负责关闭。
  SqliteNamespaceStore openDocumentStore();
}
