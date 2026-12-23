// 管理模型配置列表、显式目标切换与按用途分配，只在提交验证成功后更新当前快照。
import 'package:flutter/foundation.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/model_usage_purpose.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/repositories/model_configuration_exchange_repository.dart';
import '../../domain/services/model_configuration_import.dart';
import '../../domain/services/model_configuration_validation.dart';
import 'model_configuration_feedback.dart';

final class ModelSettingsViewModel extends ChangeNotifier {
  ModelSettingsViewModel({required this._repository, this.exchange});

  final ModelConnectionRepository _repository;
  final ModelConfigurationExchangeRepository? exchange;
  bool _exchanging = false;
  ModelConfiguration? preview;
  ModelConfiguration? _importBase;
  ModelConfiguration? _importNext;

  Future<void> pickImport() async {
    if (_disposed || busy || !loaded || exchange == null || preview != null) return;
    _exchanging = true; _error = null; notifyListeners();
    try {
      final value = await exchange!.pick();
      if (!_disposed) { preview = value; _importBase = configuration; _importNext = null; }
    } on ModelConfigurationExchangeException catch (error) { _error = error.message; }
      on Exception { _error = '无法导入模型配置。'; }
    finally { _exchanging = false; if (!_disposed) notifyListeners(); }
  }

  void cancelImport() {
    if (_disposed || busy) return;
    preview = null; _importBase = null; _importNext = null; notifyListeners();
  }

  Future<ModelConfiguration?> confirmImport() async {
    if (_disposed || busy || preview == null || _importBase == null) return null;
    try {
      _importNext ??= appendModelConfiguration(_importBase!, preview!);
    } catch (error) {
      _error = configurationMessage(error); notifyListeners(); return null;
    }
    final result = await commit(_importNext!);
    if (result != null) cancelImport();
    return result;
  }

  Future<void> exportConfiguration() async {
    if (_disposed || busy || !loaded || preview != null || exchange == null) return;
    _exchanging = true; _error = null; notifyListeners();
    try { await exchange!.export(configuration); }
    on ModelConfigurationExchangeException catch (error) { _error = error.message; }
    on Exception { _error = '无法导出模型配置。'; }
    finally { _exchanging = false; if (!_disposed) notifyListeners(); }
  }
  ModelConfiguration? _configuration;
  bool _loading = false;
  bool _saving = false;
  bool _disposed = false;
  String? _error;

  ModelConfiguration get configuration =>
      _configuration ?? ModelConfiguration();
  bool get loading => _loading;
  bool get saving => _saving;
  bool get busy => _loading || _saving || _exchanging;
  bool get loaded => _configuration != null;
  bool get loadFailed => !loaded && _error != null;
  String? get error => _error;

  Future<void> load() async {
    if (_disposed || busy) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final value = await _repository.loadConfiguration();
      ModelConfigurationValidation.check(value);
      if (!_disposed) _configuration = value;
    } catch (error) {
      if (!_disposed) _error = configurationMessage(error, loading: true);
    } finally {
      if (!_disposed) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<ModelConfiguration?> commit(ModelConfiguration draft) async {
    if (_disposed || busy || !loaded) return null;
    _saving = true;
    _error = null;
    notifyListeners();
    try {
      ModelConfigurationValidation.check(draft);
      final saved = await _repository.commitConfiguration(
        draft,
        expectedRevision: draft.revision,
      );
      if (_disposed) return null;
      _configuration = saved;
      return saved;
    } catch (error) {
      if (!_disposed) _error = configurationMessage(error);
      return null;
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  Future<ModelConfiguration?> setContextTokens(
    int? value, {
    required ModelConfiguration expected,
  }) async {
    if (!identical(_configuration, expected)) {
      _error = '配置已变化，请重新打开预算设置。';
      notifyListeners();
      return null;
    }
    return commit(expected.withContextTokens(value));
  }

  Future<ModelConfiguration?> select(ModelTarget? target) =>
      commit(configuration.select(target));

  /// 更新单个模型的独立覆盖项（上下文窗口与流式传输方式），保留其余供应商配置。
  Future<ModelConfiguration?> updateModelOverrides(
    ModelReference reference, {
    required bool? streamingOverride,
    required int? contextTokens,
  }) async {
    final provider = configuration.provider(reference.providerId);
    if (provider == null || !provider.modelIds.contains(reference.modelId)) {
      return null;
    }
    final nextStreaming = Map<String, bool>.of(provider.modelStreaming);
    if (streamingOverride == null || streamingOverride == provider.streaming) {
      nextStreaming.remove(reference.modelId);
    } else {
      nextStreaming[reference.modelId] = streamingOverride;
    }
    final nextContext = Map<String, int>.of(provider.modelContextTokens);
    if (contextTokens == null) {
      nextContext.remove(reference.modelId);
    } else {
      nextContext[reference.modelId] = contextTokens;
    }
    final updated = ModelProvider(
      id: provider.id,
      name: provider.name,
      baseUrl: provider.baseUrl,
      apiKey: provider.apiKey,
      modelIds: provider.modelIds,
      headers: provider.headers,
      extraBody: provider.extraBody,
      protocol: provider.protocol,
      reasoningEffort: provider.reasoningEffort,
      thinkingMode: provider.thinkingMode,
      defaultUserAgent: provider.defaultUserAgent,
      streaming: provider.streaming,
      modelStreaming: nextStreaming,
      modelContextTokens: nextContext,
      requestTimeoutSeconds: provider.requestTimeoutSeconds,
      maxRetries: provider.maxRetries,
    );
    return commit(configuration.putProvider(updated));
  }

  /// 为用途指定目标；null 恢复沿用主模型。
  Future<ModelConfiguration?> assignPurpose(
    ModelUsagePurpose purpose,
    ModelTarget? target,
  ) => commit(configuration.assignPurpose(purpose, target));

  Future<ModelConfiguration?> pickMember(
    ModelRoutingGroup group,
    ModelReference member,
  ) => commit(
    configuration.putGroup(
      ModelRoutingGroup(
        id: group.id,
        name: group.name,
        members: group.members,
        strategy: group.strategy,
        picked: member,
        maxAttempts: group.maxAttempts,
        version: group.version,
      ),
    ),
  );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
