// 只读加载会话模型选择目录和摘要，并为生成解析目标、路由候选与采样参数。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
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
    ChatWorldbookTokenizerProvider tokenizerProvider =
        const UnsupportedChatWorldbookTokenizerProvider(),
    int defaultMaxTokens = 1024,
  }) : _tokenizerProvider = tokenizerProvider,
       _defaultMaxTokens = defaultMaxTokens;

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

  /// 决策用途单独指定的连接优先，其次是会话模型，最后是当前目标。
  ModelTarget? decisionTarget(
    ModelConfiguration configuration,
    ChatSession session,
  ) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.decision];
    if (assigned != null && configuration.contains(assigned)) return assigned;
    return session.modelTarget ?? configuration.currentTarget;
  }

  /// 按会话覆盖、目标与重试路径准备本轮候选；没有可用候选时返回 null。
  ChatRouteAllocation? allocate(
    ModelConfiguration configuration, {
    required ChatSession session,
    ModelTarget? target,
    ChatTurnRouting? retry,
  }) => ChatRouteAllocation.prepare(
    configuration: configuration.select(
      target ?? session.modelTarget ?? configuration.currentTarget,
    ),
    cursors: session.routingCursors,
    retry: retry,
    tokenizerProvider: _tokenizerProvider,
  );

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
    final target = override ?? configuration!.currentTarget;
    return configuration!.label(target) ??
        (target == null ? '未选择模型' : '当前选择不可用');
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    super.dispose();
  }
}
