// 将配置校验与并发写入失败映射为不回显凭据的恢复提示。
import '../../domain/models/model_configuration_failure.dart';
import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import 'model_connection_feedback.dart';
import 'model_request_parameters_feedback.dart';

String configurationMessage(Object error, {bool loading = false}) {
  if (error is ModelRequestParametersFailure) {
    return error.kind.message;
  }
  if (error is ModelConnectionFailure) return error.message;
  if (error is ModelConfigurationFailure) {
    return switch (error.kind) {
      ModelConfigurationFailureKind.load => '读取失败，请重试。',
      ModelConfigurationFailureKind.save => '保存失败，请重试。',
      ModelConfigurationFailureKind.conflict => '配置已更改，请重新读取后再保存。',
      ModelConfigurationFailureKind.invalid => '检查名称、模型和路由设置。',
      ModelConfigurationFailureKind.referenced => '仍有配置引用此模型，请先移除引用。',
      ModelConfigurationFailureKind.tooLarge => '配置数量已达上限，请减少后重试。',
    };
  }
  return loading ? '读取失败，请重试。' : '保存失败，请重试。';
}
