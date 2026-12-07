// 兼容变量 owner 复用无业务的同文档 CAS 回执，不另建变量数据源。
import 'package:nyx/core/storage/json_cas_document.dart';

export 'package:nyx/core/storage/json_cas_document.dart';

typedef TavernVariableScopeDocument = JsonCasDocument;
