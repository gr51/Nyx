// 为导入模型配置分配全新身份并保留当前配置、密钥、目标选择与按用途目标。
import 'package:nyx/domain/services/opaque_id.dart';
import '../models/model_configuration.dart';
import '../models/model_provider.dart';
import '../models/model_reference.dart';
import '../models/model_routing_group.dart';
import 'model_configuration_validation.dart';

ModelConfiguration appendModelConfiguration(ModelConfiguration current, ModelConfiguration imported) {
  ModelConfigurationValidation.check(imported);
  final used = {...current.providers.map((value) => value.id), ...current.groups.map((value) => value.id)};
  String fresh() {
    var id = 'import-${newOpaqueId()}';
    while (!used.add(id)) { id = 'import-${newOpaqueId()}'; }
    return id;
  }
  final ids = {for (final value in imported.providers) value.id: fresh()};
  ModelReference remap(ModelReference ref) => ModelReference(providerId: ids[ref.providerId]!, modelId: ref.modelId);
  final result = ModelConfiguration(
    revision: current.revision, currentTarget: current.currentTarget,
    contextTokens: current.contextTokens,
    purposeTargets: current.purposeTargets,
    providers: [...current.providers, for (final p in imported.providers)
      ModelProvider(id: ids[p.id]!, name: p.name, baseUrl: p.baseUrl, apiKey: '',
        headers: {for (final name in p.headers.keys) name: ''},
        extraBody: p.extraBody, modelIds: p.modelIds,
        requestTimeoutSeconds: p.requestTimeoutSeconds)],
    groups: [...current.groups, for (final g in imported.groups)
      ModelRoutingGroup(id: fresh(), name: g.name, members: g.members.map(remap).toList(),
        strategy: g.strategy, picked: g.picked == null ? null : remap(g.picked!), maxAttempts: g.maxAttempts)],
  );
  ModelConfigurationValidation.check(result);
  return result;
}
