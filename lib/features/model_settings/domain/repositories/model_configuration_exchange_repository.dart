// 定义不含密钥或当前选择的模型配置文件交换边界。
import '../models/model_configuration.dart';

abstract interface class ModelConfigurationExchangeRepository {
  Future<ModelConfiguration?> pick();
  Future<void> export(ModelConfiguration configuration);
}
final class ModelConfigurationExchangeException implements Exception {
  const ModelConfigurationExchangeException(this.message);
  final String message;
}
