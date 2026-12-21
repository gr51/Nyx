// 声明已加载的会话变量写入绑定，供控制器在原文档边界上建立同步镜像。
import '../services/variable_document_owner.dart';
import 'variable_snapshot.dart';
import '../services/variable_write_port.dart';

abstract interface class VariableBinding implements VariableWritePort {
  VariableSnapshot get snapshot;
  VariableWriteLease get lease;
}

typedef OpenVariableBinding = Future<VariableBinding> Function(VariableWriteLease lease);
