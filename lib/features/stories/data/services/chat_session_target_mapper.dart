// 严格校验会话保存的非凭据模型引用，不依赖引用仍存在于全局目录。
import 'package:nyx/features/model_settings/data/services/model_reference_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';

abstract final class ChatSessionTargetMapper {
  static Map<String, Object?>? encode(ModelTarget? value) =>
      ModelReferenceMapper.target(value);

  static ModelTarget? read(Object? value) {
    final target = ModelReferenceMapper.readTarget(value);
    switch (target) {
      case DirectModelTarget(:final reference):
        if (!ModelConfigurationValidation.validId(reference.providerId)) {
          throw const FormatException('Invalid session model reference');
        }
        ModelConnectionValidation.normalizeModelId(reference.modelId);
      case RoutingModelTarget(:final groupId):
        if (!ModelConfigurationValidation.validId(groupId)) {
          throw const FormatException('Invalid session routing reference');
        }
      case null:
        break;
    }
    return target;
  }
}
