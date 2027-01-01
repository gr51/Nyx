// 校验整个配置、当前目标与按用途目标的引用完整性，复用连接字段校验并限制目录规模。
import '../models/model_configuration.dart';
import '../models/model_configuration_failure.dart';
import '../models/model_connection.dart';
import '../models/model_connection_validation.dart';
import '../models/model_request_parameters_validation.dart';
import '../models/model_reference.dart';
import '../models/model_routing_group.dart';
import '../models/model_target.dart';
import '../models/model_usage_purpose.dart';

abstract final class ModelConfigurationValidation {
  static const maxProviders = 32,
      maxGroups = 64,
      maxModels = 512,
      maxMembers = 8;
  static const maxRevision = 0x1fffffffffffff;
  static final _id = RegExp(r'^[a-z0-9][a-z0-9-]{0,95}$');
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  static bool validId(String id) => _id.stringMatch(id) == id;
  static String name(String value) {
    if (_controls.hasMatch(value) ||
        value.trim().isEmpty ||
        value.length > 80) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.invalid,
      );
    }
    return value.trim();
  }

  static void check(ModelConfiguration value) {
    void invalid() => throw const ModelConfigurationFailure(
      ModelConfigurationFailureKind.invalid,
    );
    void missingReference() => throw const ModelConfigurationFailure(
      ModelConfigurationFailureKind.referenced,
    );
    if (value.revision < 0 || value.revision > maxRevision) invalid();
    if (value.contextTokens != null &&
        (value.contextTokens! < 1 ||
            value.contextTokens! > ModelConfiguration.maxContextTokens)) {
      invalid();
    }
    if (value.providers.length > maxProviders ||
        value.groups.length > maxGroups) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.tooLarge,
      );
    }
    final providerIds = <String>{}, groupIds = <String>{};
    for (final p in value.providers) {
      if (!validId(p.id) || !providerIds.add(p.id) || name(p.name) != p.name) {
        invalid();
      }
      if (ModelConnectionValidation.normalizeBaseUrl(p.baseUrl) != p.baseUrl ||
          ModelConnectionValidation.normalizeApiKey(p.apiKey) != p.apiKey) {
        invalid();
      }
      if (!ModelConnection.validRequestTimeout(p.requestTimeoutSeconds) ||
          !ModelConnection.validMaxRetries(p.maxRetries)) {
        invalid();
      }
      try {
        ModelRequestParametersValidation.normalizeHeaders(p.headers);
        ModelRequestParametersValidation.normalizeExtraBody(p.extraBody);
      } catch (_) {
        invalid();
      }
      if (p.modelIds.length > maxModels) {
        throw const ModelConfigurationFailure(
          ModelConfigurationFailureKind.tooLarge,
        );
      }
      final ids = <String>{};
      for (final id in p.modelIds) {
        final normalized = ModelConnectionValidation.normalizeModelId(id);
        if (normalized != id || !ids.add(normalized)) {
          invalid();
        }
      }
      if (p.modelStreaming.keys.any((id) => !ids.contains(id))) {
        invalid();
      }
      for (final entry in p.modelContextTokens.entries) {
        if (!ids.contains(entry.key) ||
            entry.value < 1 ||
            entry.value > ModelConfiguration.maxContextTokens) {
          invalid();
        }
      }
    }
    for (final g in value.groups) {
      if (!validId(g.id) ||
          !groupIds.add(g.id) ||
          name(g.name) != g.name ||
          g.version < 1 ||
          g.version > maxRevision ||
          g.members.isEmpty ||
          g.members.length > maxMembers ||
          g.members.toSet().length != g.members.length ||
          g.maxAttempts < 1 ||
          g.maxAttempts > g.members.length ||
          (g.strategy != ModelRoutingStrategy.ordered && g.maxAttempts != 1) ||
          (g.picked != null && !g.members.contains(g.picked)) ||
          (g.strategy == ModelRoutingStrategy.manual && g.picked == null)) {
        invalid();
      }
      for (final ref in g.members) {
        if (!value.containsModel(ref)) missingReference();
      }
    }
    switch (value.currentTarget) {
      case DirectModelTarget(:final reference):
        if (!value.containsModel(reference)) missingReference();
      case RoutingModelTarget(:final groupId):
        if (value.group(groupId) == null) missingReference();
      case null:
        break;
    }
    for (final entry in value.purposeTargets.entries) {
      if (entry.key == ModelUsagePurpose.chat) invalid();
      if (!value.contains(entry.value)) missingReference();
    }
  }

  static List<String> referringGroups(
    ModelConfiguration value,
    ModelReference ref,
  ) => [
    for (final g in value.groups)
      if (g.members.contains(ref)) g.name,
  ];
}
