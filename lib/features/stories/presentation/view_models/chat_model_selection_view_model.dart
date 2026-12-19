// 只读加载会话模型选择目录和摘要，并为生成解析目标、路由候选与采样参数。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';

final class ChatModelSelectionViewModel extends ChangeNotifier {
  ChatModelSelectionViewModel(
    this._repository, {
    this._tokenizerProvider =
        const UnsupportedChatWorldbookTokenizerProvider(),
    this._defaultMaxTokens = 1024,
  });

  final ModelConnectionRepository _repository;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final int _defaultMaxTokens;
  ModelConfiguration? configuration;
  bool loading = false;
  bool loadFailed = false;
  int _request = 0;
  bool _disposed = false;

  Future<void> load() async {
    if (_disposed) return;
    final request = ++_request;
    loading = true;
    loadFailed = false;
    notifyListeners();
    try {
      final value = await _repository.loadConfiguration();
      if (!_disposed && request == _request) configuration = value;
    } catch (_) {
      if (!_disposed && request == _request) loadFailed = true;
    } finally {
      if (!_disposed && request == _request) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// 读取权威配置；生成路径不经过 UI 的加载状态。
  Future<ModelConfiguration> loadConfiguration() =>
      _repository.loadConfiguration();

  /// 返回当前会话实际会采用的模型目标；仅读取配置，不触发生成或路由推进。
  ModelTarget? effectiveTarget(ModelConfiguration configuration, ChatSession session) =>
      _resolveEffectiveTarget(configuration, sessionTarget: session.modelTarget);

  /// 决策用途单独指定的连接优先，其次是会话模型、当前目标或首个可用模型。
  ModelTarget? decisionTarget(
    ModelConfiguration configuration,
    ChatSession session,
  ) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.decision];
    if (_isTargetUsable(configuration, assigned)) return assigned;
    return _resolveEffectiveTarget(
      configuration,
      sessionTarget: session.modelTarget,
    );
  }

  /// 按会话覆盖、目标与重试路径准备本轮候选；没有可用候选时返回 null。
  ChatRouteAllocation? allocate(
    ModelConfiguration configuration, {
    required ChatSession session,
    ModelTarget? target,
    ChatTurnRouting? retry,
  }) {
    final effectiveConfiguration =
        switch (session.thinkingModeOverride) {
          final mode? => configuration.withThinkingMode(mode),
          null => configuration,
        };
    return ChatRouteAllocation.prepare(
      configuration: effectiveConfiguration.select(
        _resolveEffectiveTarget(
          effectiveConfiguration,
          explicit: target,
          sessionTarget: session.modelTarget,
        ),
      ),
      cursors: session.routingCursors,
      retry: retry,
      tokenizerProvider: _tokenizerProvider,
    );
  }

  /// 按显式目标 -> 会话目标 -> 全局目标的顺序解析；仅三者均未指定时回退到首个可用模型/路由组。
  /// 若显式/会话/全局目标指向已删除或不可用的条目，保留原目标以便交由规划器报错，不静默回退。
  ModelTarget? _resolveEffectiveTarget(
    ModelConfiguration configuration, {
    ModelTarget? explicit,
    ModelTarget? sessionTarget,
  }) {
    if (explicit != null) return explicit;
    if (sessionTarget != null) return sessionTarget;
    if (configuration.currentTarget != null) return configuration.currentTarget;
    for (final provider in configuration.providers) {
      if (provider.modelIds.isNotEmpty) {
        return DirectModelTarget(
          ModelReference(
            providerId: provider.id,
            modelId: provider.modelIds.first,
          ),
        );
      }
    }
    for (final group in configuration.groups) {
      if (group.members.isNotEmpty) {
        return RoutingModelTarget(group.id);
      }
    }
    return null;
  }

  bool _isTargetUsable(ModelConfiguration configuration, ModelTarget? target) =>
      switch (target) {
        null => false,
        DirectModelTarget(:final reference) =>
          configuration.containsModel(reference),
        RoutingModelTarget(:final groupId) =>
          configuration.group(groupId)?.members.isNotEmpty ?? false,
      };

  /// 会话覆盖只替换显式参数，未指定的项沿用预设与模型默认值。
  SamplingParameters resolveSampling(SamplingParameters? preset) =>
      SamplingParameters(
        temperature: preset?.temperature,
        topP: preset?.topP,
        frequencyPenalty: preset?.frequencyPenalty,
        presencePenalty: preset?.presencePenalty,
        maxTokens: preset?.omitMaxTokens == true
            ? null
            : preset?.maxTokens ?? _defaultMaxTokens,
        omitMaxTokens: preset?.omitMaxTokens == true,
      );

  bool hasUsableTarget(ModelTarget? sessionTarget) {
    final config = configuration;
    if (config == null) return false;
    return _isTargetUsable(
      config,
      _resolveEffectiveTarget(config, sessionTarget: sessionTarget),
    );
  }

  bool available(ModelTarget? target) => switch (target) {
    null => configuration != null,
    DirectModelTarget(:final reference) =>
      configuration?.containsModel(reference) ?? false,
    RoutingModelTarget(:final groupId) =>
      configuration?.group(groupId)?.members.isNotEmpty ?? false,
  };

  String label(ModelTarget? override) {
    if (loadFailed) return '无法读取模型配置';
    if (configuration == null) return '读取模型配置';
    if (override != null) {
      return configuration!.label(override) ?? '当前选择不可用';
    }
    final target = _resolveEffectiveTarget(configuration!);
    return configuration!.label(target) ?? '未选择模型';
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    super.dispose();
  }
}
