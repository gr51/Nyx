// 表示供应商、路由组、当前目标与按用途连接的不可变配置快照，读取摘要不推进路由。
import 'model_connection.dart';
import 'model_provider.dart';
import 'model_reference.dart';
import 'model_routing_group.dart';
import 'model_target.dart';
import 'model_usage_purpose.dart';

final class ModelConfiguration {
  ModelConfiguration({
    this.revision = 0,
    List<ModelProvider> providers = const [],
    List<ModelRoutingGroup> groups = const [],
    this.currentTarget,
    this.contextTokens,
    Map<ModelUsagePurpose, ModelTarget> purposeTargets = const {},
  }) : providers = List.unmodifiable(providers),
       groups = List.unmodifiable(groups),
       purposeTargets = Map.unmodifiable(purposeTargets);

  final int revision;
  final List<ModelProvider> providers;
  final List<ModelRoutingGroup> groups;
  final ModelTarget? currentTarget;

  /// Total context window used when neither a session nor a preset overrides it.
  final int? contextTokens;
  static const maxContextTokens = 2000000;

  /// 单独指定连接的用途；缺少的用途沿用 [currentTarget]。主聊天不在此保存。
  final Map<ModelUsagePurpose, ModelTarget> purposeTargets;

  /// 解析某用途实际使用的目标：未单独指定或指向已删除项时回退到当前目标；
  /// 不走主模型的用途（embedding）此时返回 null。
  ModelTarget? resolveTargetFor(ModelUsagePurpose purpose) {
    if (purpose == ModelUsagePurpose.chat) return currentTarget;
    final target = purposeTargets[purpose];
    if (target != null && contains(target)) return target;
    return purpose.inheritsCurrentTarget ? currentTarget : null;
  }

  bool contains(ModelTarget target) => switch (target) {
    DirectModelTarget(:final reference) => containsModel(reference),
    RoutingModelTarget(:final groupId) => group(groupId) != null,
  };

  /// 为某用途指定目标；传入 null 恢复沿用当前目标。
  ModelConfiguration assignPurpose(
    ModelUsagePurpose purpose,
    ModelTarget? target,
  ) => _copy(
    purposeTargets: {
      for (final entry in purposeTargets.entries)
        if (entry.key != purpose) entry.key: entry.value,
      if (target != null && purpose != ModelUsagePurpose.chat) purpose: target,
    },
  );

  ModelConfiguration withContextTokens(int? value) =>
      _copy(contextTokens: () => value);

  ModelConfiguration _copy({
    int? revision,
    List<ModelProvider>? providers,
    List<ModelRoutingGroup>? groups,
    ModelTarget? Function()? currentTarget,
    int? Function()? contextTokens,
    Map<ModelUsagePurpose, ModelTarget>? purposeTargets,
  }) => ModelConfiguration(
    revision: revision ?? this.revision,
    providers: providers ?? this.providers,
    groups: groups ?? this.groups,
    currentTarget: currentTarget == null ? this.currentTarget : currentTarget(),
    contextTokens: contextTokens == null ? this.contextTokens : contextTokens(),
    purposeTargets: purposeTargets ?? this.purposeTargets,
  );

  /// 删除或改动供应商、路由组后，丢弃失效的用途指定，使其回退到当前目标。
  ModelConfiguration _prunePurposes() {
    final kept = {
      for (final entry in purposeTargets.entries)
        if (contains(entry.value)) entry.key: entry.value,
    };
    return kept.length == purposeTargets.length
        ? this
        : _copy(purposeTargets: kept);
  }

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

  /// 解析目标模型生效的上下文窗口（优先单模型配置，回退全局默认）。
  int? effectiveContextTokensFor(ModelTarget? target) {
    final resolved = target ?? currentTarget;
    final perModel = switch (resolved) {
      DirectModelTarget(:final reference) =>
        connection(reference)?.contextTokens,
      RoutingModelTarget(:final groupId) => switch (group(groupId)) {
        final g? =>
          connection(g.picked ?? g.members.first)?.contextTokens,
        null => null,
      },
      null => null,
    };
    return perModel ?? contextTokens;
  }

  String? label(ModelTarget? target) => switch (target) {
    DirectModelTarget(:final reference) =>
      containsModel(reference) ? reference.modelId : null,
    RoutingModelTarget(:final groupId) => group(groupId)?.name,
    null => null,
  };

  ModelConfiguration withRevision(int value) => _copy(revision: value);

  ModelConfiguration select(ModelTarget? target) =>
      _copy(currentTarget: () => target);

  ModelConfiguration putProvider(ModelProvider value) => _copy(
    providers: [
      for (final item in providers)
        if (item.id != value.id) item else value,
      if (provider(value.id) == null) value,
    ],
  )._prunePurposes();

  ModelConfiguration putGroup(ModelRoutingGroup value) {
    final previous = group(value.id);
    final next = value.withVersion(
      previous == null
          ? 1
          : previous.version + (previous.sameRouting(value) ? 0 : 1),
    );
    return _copy(
      groups: [
        for (final item in groups)
          if (item.id != value.id) item else next,
        if (previous == null) next,
      ],
    );
  }

  ModelConfiguration removeProvider(String id) =>
      _copy(providers: providers.where((p) => p.id != id).toList())
          ._prunePurposes();

  ModelConfiguration removeGroup(String id) =>
      _copy(groups: groups.where((g) => g.id != id).toList())._prunePurposes();

  @override
  String toString() => 'ModelConfiguration(revision: $revision, <redacted>)';
}
