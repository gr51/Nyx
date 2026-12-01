// 严格映射非凭据模型引用、目标类型与按用途目标，供配置和会话持久化共同使用。
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/model_usage_purpose.dart';

abstract final class ModelReferenceMapper {
  static Map<String, Object?> reference(ModelReference value) => {
    'providerId': value.providerId,
    'modelId': value.modelId,
  };

  static ModelReference readReference(Object? value) {
    final map = object(value, {'providerId', 'modelId'});
    return ModelReference(
      providerId: string(map, 'providerId'),
      modelId: string(map, 'modelId'),
    );
  }

  static Map<String, Object?>? target(ModelTarget? value) => switch (value) {
    DirectModelTarget(:final reference) => {
      'kind': 'model',
      'reference': ModelReferenceMapper.reference(reference),
    },
    RoutingModelTarget(:final groupId) => {'kind': 'group', 'groupId': groupId},
    null => null,
  };

  static ModelTarget? readTarget(Object? value) {
    if (value == null) return null;
    if (value is! Map<String, dynamic>) throw const FormatException();
    return switch (value['kind']) {
      'model' => DirectModelTarget(
        readReference(object(value, {'kind', 'reference'})['reference']),
      ),
      'group' => RoutingModelTarget(
        string(object(value, {'kind', 'groupId'}), 'groupId'),
      ),
      _ => throw const FormatException(),
    };
  }

  /// 键为用途名；主聊天沿用当前目标，不允许出现在映射里。
  static Map<String, Object?> purposeTargets(
    Map<ModelUsagePurpose, ModelTarget> value,
  ) => {
    for (final purpose in ModelUsagePurpose.assignable)
      if (value[purpose] case final assigned?) purpose.name: target(assigned),
  };

  static Map<ModelUsagePurpose, ModelTarget> readPurposeTargets(
    Object? value,
  ) {
    if (value is! Map<String, dynamic>) throw const FormatException();
    final result = <ModelUsagePurpose, ModelTarget>{};
    for (final entry in value.entries) {
      final purpose = ModelUsagePurpose.assignable
          .where((item) => item.name == entry.key)
          .firstOrNull;
      final target = readTarget(entry.value);
      if (purpose == null || target == null) throw const FormatException();
      result[purpose] = target;
    }
    return result;
  }

  static Map<String, dynamic> object(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !value.keys.every(keys.contains)) {
      throw const FormatException();
    }
    return value;
  }

  static String string(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! String) throw const FormatException();
    return value;
  }

  static int integer(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! int) throw const FormatException();
    return value;
  }

  static List<dynamic> list(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! List) throw const FormatException();
    return value;
  }
}
