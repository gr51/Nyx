// 表示供应商、路由组和当前目标的不可变配置快照，读取摘要不推进路由。
import 'model_connection.dart';
import 'model_provider.dart';
import 'model_reference.dart';
import 'model_routing_group.dart';
import 'model_target.dart';

final class ModelConfiguration {
  ModelConfiguration({
    this.revision = 0,
    List<ModelProvider> providers = const [],
    List<ModelRoutingGroup> groups = const [],
    this.currentTarget,
    this.contextTokens,
  }) : providers = List.unmodifiable(providers),
       groups = List.unmodifiable(groups);

  final int revision;
  final List<ModelProvider> providers;
  final List<ModelRoutingGroup> groups;
  final ModelTarget? currentTarget;

  /// Total context window used when neither a session nor a preset overrides it.
  final int? contextTokens;
  static const maxContextTokens = 2000000;

  ModelConfiguration withContextTokens(int? value) => ModelConfiguration(
    revision: revision,
    providers: providers,
    groups: groups,
    currentTarget: currentTarget,
    contextTokens: value,
  );

  ModelProvider? provider(String id) {
    for (final value in providers) {
      if (value.id == id) return value;
    }
    return null;
  }

  ModelRoutingGroup? group(String id) {
    for (final value in groups) {
      if (value.id == id) return value;
    }
    return null;
  }

  bool containsModel(ModelReference ref) =>
      provider(ref.providerId)?.modelIds.contains(ref.modelId) ?? false;

  ModelConnection? connection(ModelReference ref) => containsModel(ref)
      ? provider(ref.providerId)!.connectionFor(ref.modelId)
      : null;

  String? label(ModelTarget? target) => switch (target) {
    DirectModelTarget(:final reference) =>
      containsModel(reference) ? reference.modelId : null,
    RoutingModelTarget(:final groupId) => group(groupId)?.name,
    null => null,
  };

  ModelConfiguration withRevision(int value) => ModelConfiguration(
    revision: value,
    providers: providers,
    groups: groups,
    currentTarget: currentTarget,
    contextTokens: contextTokens,
  );

  ModelConfiguration select(ModelTarget? target) => ModelConfiguration(
    revision: revision,
    providers: providers,
    groups: groups,
    currentTarget: target,
    contextTokens: contextTokens,
  );

  ModelConfiguration putProvider(ModelProvider value) => ModelConfiguration(
    revision: revision,
    providers: [
      for (final item in providers)
        if (item.id != value.id) item else value,
      if (provider(value.id) == null) value,
    ],
    groups: groups,
    currentTarget: currentTarget,
    contextTokens: contextTokens,
  );

  ModelConfiguration putGroup(ModelRoutingGroup value) {
    final previous = group(value.id);
    final next = value.withVersion(
      previous == null
          ? 1
          : previous.version + (previous.sameRouting(value) ? 0 : 1),
    );
    return ModelConfiguration(
      revision: revision,
      providers: providers,
      groups: [
        for (final item in groups)
          if (item.id != value.id) item else next,
        if (previous == null) next,
      ],
      currentTarget: currentTarget,
      contextTokens: contextTokens,
    );
  }

  ModelConfiguration removeProvider(String id) => ModelConfiguration(
    revision: revision,
    providers: providers.where((p) => p.id != id).toList(),
    groups: groups,
    currentTarget: currentTarget,
    contextTokens: contextTokens,
  );

  ModelConfiguration removeGroup(String id) => ModelConfiguration(
    revision: revision,
    providers: providers,
    groups: groups.where((g) => g.id != id).toList(),
    currentTarget: currentTarget,
    contextTokens: contextTokens,
  );

  @override
  String toString() => 'ModelConfiguration(revision: $revision, <redacted>)';
}
