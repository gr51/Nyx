// 严格映射非凭据模型引用与目标类型，供配置和会话持久化共同使用。
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_target.dart';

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
