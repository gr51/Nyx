// 抽象用当前表单连接发起一次可取消的最小真实生成，验证密钥与模型可用。
import '../models/model_connection.dart';
import '../models/model_connection_test.dart';

abstract interface class ModelConnectionTester {
  /// Sends one short real request; it may be billed by the provider.
  ModelConnectionTestRun start(ModelConnection connection);
}

abstract interface class ModelConnectionTestRun {
  /// Completes with null once [cancel] wins.
  Future<ModelConnectionTestResult?> get result;

  /// Synchronous and idempotent; aborts the underlying request.
  void cancel();
}
