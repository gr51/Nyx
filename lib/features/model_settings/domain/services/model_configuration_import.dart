// 为导入模型配置分配全新身份并保留当前配置、密钥、目标选择与按用途目标。
import 'package:nyx/domain/services/opaque_id.dart';
import '../models/model_configuration.dart';
import '../models/model_provider.dart';
import '../models/model_reference.dart';
import '../models/model_routing_group.dart';
import '../models/model_target.dart';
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
  final mappedImportedTarget = switch (imported.currentTarget) {
    DirectModelTarget(:final reference) when ids.containsKey(reference.providerId) =>
      DirectModelTarget(remap(reference)),
    _ => null,
  };
  final rawResult = ModelConfiguration(
    revision: current.revision,
    currentTarget: current.currentTarget,
    contextTokens: current.contextTokens,
    purposeTargets: current.purposeTargets,
    providers: [
      ...current.providers,
      for (final p in imported.providers)
        ModelProvider(
          id: ids[p.id]!,
          name: p.name,
          baseUrl: p.baseUrl,
          apiKey: '',
          headers: {for (final name in p.headers.keys) name: ''},
          extraBody: p.extraBody,
          protocol: p.protocol,
          reasoningEffort: p.reasoningEffort,
          thinkingMode: p.thinkingMode,
          defaultUserAgent: p.defaultUserAgent,
          streaming: p.streaming,
          modelStreaming: p.modelStreaming,
          modelContextTokens: p.modelContextTokens,
          modelIds: p.modelIds,
          requestTimeoutSeconds: p.requestTimeoutSeconds,
        ),
    ],
    groups: [
      ...current.groups,
      for (final g in imported.groups)
        ModelRoutingGroup(
          id: fresh(),
          name: g.name,
          members: g.members.map(remap).toList(),
          strategy: g.strategy,
          picked: g.picked == null ? null : remap(g.picked!),
          maxAttempts: g.maxAttempts,
        ),
    ],
  );
  final resolvedTarget =
      (rawResult.currentTarget != null &&
              rawResult.contains(rawResult.currentTarget!))
          ? rawResult.currentTarget
          : (mappedImportedTarget != null &&
                    rawResult.contains(mappedImportedTarget))
                ? mappedImportedTarget
                : _firstAvailableTarget(rawResult);
  final result = rawResult.select(resolvedTarget);
  ModelConfigurationValidation.check(result);
  return result;
}

ModelTarget? _firstAvailableTarget(ModelConfiguration config) {
  for (final provider in config.providers) {
    if (provider.modelIds.isNotEmpty) {
      return DirectModelTarget(
        ModelReference(providerId: provider.id, modelId: provider.modelIds.first),
      );
    }
  }
  for (final group in config.groups) {
    if (group.members.isNotEmpty) {
      return RoutingModelTarget(group.id);
    }
  }
  return null;
}
