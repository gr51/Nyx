// 管理供应商连接、自定义请求参数及请求超时草稿，隔离目录响应、执行可取消的连接测试并阻止无效参数保存。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import '../../domain/models/model_connection.dart';
import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_connection_test.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/provider_presets.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/repositories/model_connection_tester.dart';
import '../../domain/services/model_configuration_validation.dart';
import 'model_configuration_feedback.dart';
import 'model_connection_feedback.dart';
import 'model_copy_name.dart';
import 'model_request_parameters_feedback.dart';

final class ModelProviderViewModel extends ChangeNotifier {
  ModelProviderViewModel({
    required this.repository,
    required ModelConfiguration configuration,
    this.connectionTester,
    ModelProvider? provider,
    bool duplicate = false,
  }) : assert(!duplicate || provider != null),
       _base = configuration,
       id = duplicate || provider == null
           ? 'provider-${newOpaqueId()}'
           : provider.id {
    _assign(duplicate ? null : provider);
    if (duplicate && provider != null) {
      _assigning = true;
      name.text = modelCopyName(
        provider.name,
        configuration.providers.map((item) => item.name),
      );
      baseUrl.text = provider.baseUrl;
      _modelIds = [...provider.modelIds];
      // Header values follow the same credential policy as the API key.
      _headers = Map.unmodifiable({
        for (final name in provider.headers.keys) name: '',
      });
      _extraBody = provider.extraBody;
      _protocol = provider.protocol;
      _reasoningEffort = provider.reasoningEffort;
      _thinkingMode = provider.thinkingMode;
      _defaultUserAgent = provider.defaultUserAgent;
      _streaming = provider.streaming;
      _modelStreaming = Map.of(provider.modelStreaming);
      _modelContextTokens = Map.of(provider.modelContextTokens);
      final bodyText = _formatExtraBody(_extraBody);
      extraBody.text = bodyText;
      _originalExtraBodyText = bodyText;
      requestTimeout.text = provider.requestTimeoutSeconds?.toString() ?? '';
      _originalRequestTimeoutText = requestTimeout.text;
      _maxRetries = provider.maxRetries;
      _last = _input;
      _assigning = false;
    }
    name.addListener(_edit);
    requestTimeout.addListener(_timeoutEdit);
    baseUrl.addListener(_edit);
    apiKey.addListener(_edit);
    extraBody.addListener(_extraBodyEdit);
  }

  final ModelConnectionRepository repository;

  /// Absent when the host offers no real request path; the test is hidden.
  final ModelConnectionTester? connectionTester;
  final String id;
  final name = TextEditingController();
  final baseUrl = TextEditingController();
  final apiKey = TextEditingController();

  /// Blank text means an empty object; invalid text stays available for editing.
  final extraBody = TextEditingController();

  /// 请求超时（秒）；留空沿用默认值。
  final requestTimeout = TextEditingController();
  String _originalRequestTimeoutText = '';
  ModelConfiguration _base;
  ModelTarget? _target;
  List<String> _modelIds = [];
  List<String>? _catalog;
  (String, String, String) _original = ('', '', '');
  (String, String, String) _last = ('', '', '');
  List<String> _originalModels = [];
  Map<String, String> _headers = const {};
  Map<String, String> _originalHeaders = const {};
  Map<String, Object?> _extraBody = const {};
  String _originalExtraBodyText = '';
  ModelProtocol _protocol = ModelProtocol.openAiChat;
  ModelProtocol _originalProtocol = ModelProtocol.openAiChat;
  ReasoningEffort _reasoningEffort = ReasoningEffort.auto;
  ReasoningEffort _originalReasoningEffort = ReasoningEffort.auto;
  ThinkingMode _thinkingMode = ThinkingMode.auto;
  ThinkingMode _originalThinkingMode = ThinkingMode.auto;
  DefaultUserAgent _defaultUserAgent = DefaultUserAgent.browser;
  DefaultUserAgent _originalDefaultUserAgent = DefaultUserAgent.browser;
  bool _streaming = true;
  bool _originalStreaming = true;
  Map<String, bool> _modelStreaming = {};
  Map<String, bool> _originalModelStreaming = const {};
  Map<String, int> _modelContextTokens = {};
  Map<String, int> _originalModelContextTokens = const {};
  int _maxRetries = 0;
  int _originalMaxRetries = 0;
  ModelRequestParametersFailureKind? _headerErrorKind;
  ModelRequestParametersFailureKind? _extraBodyErrorKind;
  int _endpointRevision = 0;
  int? _fetchingRevision;
  Object? _catalogFetchToken;
  ModelCatalogRequest? _catalogRequest;
  ModelConnectionTestRun? _testRun;
  ModelConnectionTestResult? _testResult;
  String? _testModelId;
  bool _disposed = false, _assigning = false, _saving = false, _showKey = false;
  String? nameError,
      addressError,
      timeoutError,
      keyError,
      modelsError,
      saveError,
      catalogError;
  bool conflict = false;

  ModelConfiguration get configuration => _base;
  List<String> get modelIds => List.unmodifiable(_modelIds);
  ModelProtocol get protocol => _protocol;
  ReasoningEffort get reasoningEffort => _reasoningEffort;
  ThinkingMode get thinkingMode => _thinkingMode;
  DefaultUserAgent get defaultUserAgent => _defaultUserAgent;
  bool get streaming => _streaming;
  int get maxRetries => _maxRetries;
  Map<String, bool> get modelStreaming => Map.unmodifiable(_modelStreaming);
  Map<String, int> get modelContextTokens =>
      Map.unmodifiable(_modelContextTokens);
  bool isModelStreaming(String modelId) =>
      _modelStreaming[modelId] ?? _streaming;
  bool hasModelStreamingOverride(String modelId) =>
      _modelStreaming.containsKey(modelId);
  int? modelContextTokensFor(String modelId) => _modelContextTokens[modelId];

  /// Values are credentials. Never log or include them in diagnostics.
  Map<String, String> get headers => _headers;
  ModelRequestParametersFailureKind? get headerErrorKind => _headerErrorKind;
  ModelRequestParametersFailureKind? get extraBodyErrorKind =>
      _extraBodyErrorKind;
  String? get headerError => _headerErrorKind?.message;
  String? get extraBodyError => _extraBodyErrorKind?.message;
  List<String> get catalog => _catalog ?? const [];
  bool get hasCatalog => _catalog != null;
  bool get saving => _saving;
  bool get testing => _testRun != null;
  ModelConnectionTestResult? get testResult => _testResult;
  String? get testModelId => _testModelId;
  bool get showKey => _showKey;
  int get endpointRevision => _endpointRevision;
  bool get fetching => _fetchingRevision == _endpointRevision;
  (String, String, String) get _input => (name.text, baseUrl.text, apiKey.text);
  bool get dirty =>
      _input != _original ||
      !listEquals(_modelIds, _originalModels) ||
      !_sameHeaders(_headers, _originalHeaders) ||
      extraBody.text != _originalExtraBodyText ||
      _protocol != _originalProtocol ||
      _reasoningEffort != _originalReasoningEffort ||
      _thinkingMode != _originalThinkingMode ||
      _defaultUserAgent != _originalDefaultUserAgent ||
      _streaming != _originalStreaming ||
      _maxRetries != _originalMaxRetries ||
      !mapEquals(_modelStreaming, _originalModelStreaming) ||
      !mapEquals(_modelContextTokens, _originalModelContextTokens) ||
      requestTimeout.text != _originalRequestTimeoutText ||
      _headerErrorKind != null ||
      _extraBodyErrorKind != null ||
      _target != _base.currentTarget;

  void _assign(ModelProvider? provider) {
    _assigning = true;
    name.text = provider?.name ?? '';
    baseUrl.text = provider?.baseUrl ?? '';
    apiKey.text = provider?.apiKey ?? '';
    _modelIds = [...?provider?.modelIds];
    _headers = provider?.headers ?? const {};
    _originalHeaders = _headers;
    _extraBody = provider?.extraBody ?? const {};
    _protocol = provider?.protocol ?? ModelProtocol.openAiChat;
    _originalProtocol = _protocol;
    _reasoningEffort = provider?.reasoningEffort ?? ReasoningEffort.auto;
    _originalReasoningEffort = _reasoningEffort;
    _thinkingMode = provider?.thinkingMode ?? ThinkingMode.auto;
    _originalThinkingMode = _thinkingMode;
    _defaultUserAgent =
        provider?.defaultUserAgent ?? DefaultUserAgent.browser;
    _originalDefaultUserAgent = _defaultUserAgent;
    _streaming = provider?.streaming ?? true;
    _originalStreaming = _streaming;
    _modelStreaming = Map.of(provider?.modelStreaming ?? const {});
    _originalModelStreaming = Map.unmodifiable(_modelStreaming);
    _modelContextTokens = Map.of(provider?.modelContextTokens ?? const {});
    _originalModelContextTokens = Map.unmodifiable(_modelContextTokens);
    final bodyText = _formatExtraBody(_extraBody);
    extraBody.text = bodyText;
    _originalExtraBodyText = bodyText;
    requestTimeout.text = provider?.requestTimeoutSeconds?.toString() ?? '';
    _originalRequestTimeoutText = requestTimeout.text;
    _maxRetries = provider?.maxRetries ?? 0;
    _originalMaxRetries = _maxRetries;
    timeoutError = null;
    _headerErrorKind = _extraBodyErrorKind = null;
    _target = _base.currentTarget;
    _original = _last = _input;
    _originalModels = [..._modelIds];
    _invalidateCatalog();
    _assigning = false;
  }

  void _edit() {
    if (_disposed || _assigning || _last == _input) return;
    if (_last.$2 != baseUrl.text || _last.$3 != apiKey.text) {
      _invalidateCatalog();
    }
    nameError = addressError = keyError = saveError = null;
    _last = _input;
    notifyListeners();
  }

  static String _formatExtraBody(Map<String, Object?> value) => value.isEmpty
      ? ''
      : const JsonEncoder.withIndent('  ').convert(value);

  void _extraBodyEdit() {
    if (_disposed || _assigning) {
      return;
    }
    final source = extraBody.text;
    saveError = null;
    if (source.trim().isEmpty) {
      _extraBody = const {};
      _extraBodyErrorKind = null;
    } else {
      try {
        _extraBody = ModelRequestParametersValidation.parseExtraBody(source);
        _extraBodyErrorKind = null;
      } on ModelRequestParametersFailure catch (error) {
        _extraBodyErrorKind = error.kind;
      }
    }
    notifyListeners();
  }

  void _timeoutEdit() {
    if (_disposed || _assigning) return;
    timeoutError = saveError = null;
    notifyListeners();
  }

  /// 解析请求超时；格式或范围无效时返回 false 并设置提示。
  (bool, int?) _parseTimeout() {
    final source = requestTimeout.text.trim();
    if (source.isEmpty) return (true, null);
    final value = int.tryParse(source);
    if (value == null || !ModelConnection.validRequestTimeout(value)) {
      timeoutError =
          '填写 ${ModelConnection.minRequestTimeoutSeconds}–'
          '${ModelConnection.maxRequestTimeoutSeconds} 的整数，留空使用默认值';
      return (false, null);
    }
    return (true, value);
  }

  void toggleKeyVisibility() {
    if (_disposed || saving) return;
    _showKey = !_showKey;
    notifyListeners();
  }

  void setProtocol(ModelProtocol value) {
    if (_disposed || saving || _protocol == value) return;
    _protocol = value;
    _invalidateCatalog();
    saveError = null;
    notifyListeners();
  }

  void setReasoningEffort(ReasoningEffort value) {
    if (_disposed || saving || _reasoningEffort == value) return;
    _reasoningEffort = value;
    saveError = null;
    notifyListeners();
  }

  void setThinkingMode(ThinkingMode value) {
    if (_disposed || saving || _thinkingMode == value) return;
    _thinkingMode = value;
    saveError = null;
    notifyListeners();
  }

  void setDefaultUserAgent(DefaultUserAgent value) {
    if (_disposed || saving || _defaultUserAgent == value) return;
    _defaultUserAgent = value;
    _invalidateCatalog();
    saveError = null;
    notifyListeners();
  }

  void setStreaming(bool value) {
    if (_disposed || saving || _streaming == value) return;
    _streaming = value;
    saveError = null;
    notifyListeners();
  }

  void toggleModelStreaming(String modelId) {
    if (_disposed || saving || !_modelIds.contains(modelId)) return;
    final next = !isModelStreaming(modelId);
    if (next == _streaming) {
      _modelStreaming.remove(modelId);
    } else {
      _modelStreaming[modelId] = next;
    }
    saveError = null;
    notifyListeners();
  }

  void setModelStreamingOverride(String modelId, bool? value) {
    if (_disposed || saving || !_modelIds.contains(modelId)) return;
    if (value == null || value == _streaming) {
      if (!_modelStreaming.containsKey(modelId)) return;
      _modelStreaming.remove(modelId);
    } else {
      if (_modelStreaming[modelId] == value) return;
      _modelStreaming[modelId] = value;
    }
    saveError = null;
    notifyListeners();
  }

  void setModelContextTokens(String modelId, int? tokens) {
    if (_disposed || saving || !_modelIds.contains(modelId)) return;
    if (tokens == null) {
      if (!_modelContextTokens.containsKey(modelId)) return;
      _modelContextTokens.remove(modelId);
    } else {
      if (tokens < 1 || tokens > ModelConfiguration.maxContextTokens) return;
      if (_modelContextTokens[modelId] == tokens) return;
      _modelContextTokens[modelId] = tokens;
    }
    saveError = null;
    notifyListeners();
  }

  void setMaxRetries(int count) {
    if (_disposed || saving) return;
    final clamped = count.clamp(
      ModelConnection.minMaxRetries,
      ModelConnection.maxMaxRetries,
    );
    if (_maxRetries == clamped) return;
    _maxRetries = clamped;
    saveError = null;
    notifyListeners();
  }

  /// 套用供应商快捷预设，仅填充名称、协议、接口地址和推荐模型，不改动已有 API Key。
  void applyPreset(ProviderPreset preset) {
    if (_disposed || saving) return;
    _assigning = true;
    if (preset.baseUrl.isNotEmpty) {
      name.text = preset.name;
      baseUrl.text = preset.baseUrl;
    } else if (name.text.trim().isEmpty) {
      name.text = preset.name;
    }
    _protocol = preset.protocol;
    if (preset.modelIds.isNotEmpty) {
      final merged = <String>{...preset.modelIds, ..._modelIds};
      if (merged.length <= ModelConfigurationValidation.maxModels) {
        _modelIds = merged.toList();
      }
    }
    _invalidateCatalog();
    nameError = addressError = modelsError = saveError = null;
    _last = _input;
    _assigning = false;
    notifyListeners();
  }

  static bool _sameHeaders(
    Map<String, String> a,
    Map<String, String> b,
  ) => mapEquals(a, b) && listEquals(a.keys.toList(), b.keys.toList());

  bool _headerFailure(ModelRequestParametersFailureKind kind) {
    _headerErrorKind = kind;
    saveError = null;
    notifyListeners();
    return false;
  }

  bool _replaceHeaders(Map<String, String> next) {
    try {
      final normalized = ModelRequestParametersValidation.normalizeHeaders(next);
      if (!_sameHeaders(_headers, normalized)) {
        _headers = normalized;
        _invalidateCatalog();
      }
      _headerErrorKind = null;
      catalogError = null;
      saveError = null;
      notifyListeners();
      return true;
    } on ModelRequestParametersFailure catch (error) {
      return _headerFailure(error.kind);
    }
  }

  /// Rejects invalid input without replacing the last valid header list.
  bool addHeader({required String name, required String value}) {
    if (_disposed || saving) {
      return false;
    }
    try {
      ModelRequestParametersValidation.normalizeHeaders({name: value});
    } on ModelRequestParametersFailure catch (error) {
      return _headerFailure(error.kind);
    }
    if (_headers.containsKey(name)) {
      return _headerFailure(
        ModelRequestParametersFailureKind.duplicateHeaderName,
      );
    }
    return _replaceHeaders({..._headers, name: value});
  }

  /// Replaces an existing entry in place; originalName is case insensitive.
  bool updateHeader({
    required String originalName,
    required String name,
    required String value,
  }) {
    if (_disposed || saving) {
      return false;
    }
    if (originalName.length > ModelProvider.maxHeaderNameLength) {
      return false;
    }
    final original = _headers.keys
        .where((key) => key.toLowerCase() == originalName.toLowerCase())
        .firstOrNull;
    if (original == null) {
      return false;
    }
    try {
      ModelRequestParametersValidation.normalizeHeaders({name: value});
    } on ModelRequestParametersFailure catch (error) {
      return _headerFailure(error.kind);
    }
    if (_headers.keys.any(
      (key) => key != original && key.toLowerCase() == name.toLowerCase(),
    )) {
      return _headerFailure(
        ModelRequestParametersFailureKind.duplicateHeaderName,
      );
    }
    return _replaceHeaders({
      for (final entry in _headers.entries)
        if (entry.key == original) name: value else entry.key: entry.value,
    });
  }

  bool removeHeader(String name) {
    if (_disposed || saving || name.length > ModelProvider.maxHeaderNameLength) {
      return false;
    }
    final next = {..._headers};
    next.removeWhere((key, _) => key.toLowerCase() == name.toLowerCase());
    if (next.length == _headers.length) {
      return false;
    }
    return _replaceHeaders(next);
  }

  /// Cancels a rejected header edit; the last valid header list stays intact.
  bool clearHeaderError() {
    if (_disposed || saving) {
      return false;
    }
    _headerErrorKind = null;
    catalogError = null;
    notifyListeners();
    return true;
  }

  List<ModelRoutingGroup> references(String modelId) => [
    for (final group in _base.groups)
      if (group.members.contains(
        ModelReference(providerId: id, modelId: modelId),
      ))
        group,
  ];

  bool isCurrent(String modelId) =>
      _target ==
      DirectModelTarget(ModelReference(providerId: id, modelId: modelId));

  bool removeModel(
    String modelId, {
    bool clearCurrent = false,
    ModelTarget? replacement,
  }) {
    if (_disposed || saving || references(modelId).isNotEmpty) return false;
    if (isCurrent(modelId)) {
      if (!clearCurrent && replacement == null) return false;
      _target = replacement;
    }
    _modelIds.remove(modelId);
    _modelStreaming.remove(modelId);
    _modelContextTokens.remove(modelId);
    modelsError = saveError = null;
    notifyListeners();
    return true;
  }

  bool addModels(List<String> ids, {required int expectedRevision}) {
    if (_disposed || saving || expectedRevision != _endpointRevision) {
      return false;
    }
    try {
      final next = <String>{
        ..._modelIds,
        ...ids.map(ModelConnectionValidation.normalizeModelId),
      };
      if (next.length > ModelConfigurationValidation.maxModels) {
        modelsError = '每个供应商最多添加 512 个模型。';
        notifyListeners();
        return false;
      }
      _modelIds = next.toList();
      modelsError = saveError = null;
      notifyListeners();
      return true;
    } on ModelConnectionFailure catch (error) {
      modelsError = error.message;
      notifyListeners();
      return false;
    }
  }

  (String, String)? _endpoint() {
    addressError = keyError = null;
    String? address, key;
    try {
      address = ModelConnectionValidation.normalizeBaseUrl(baseUrl.text);
    } on ModelConnectionFailure catch (error) {
      addressError = error.message;
    }
    try {
      key = ModelConnectionValidation.normalizeApiKey(apiKey.text);
    } on ModelConnectionFailure catch (error) {
      keyError = error.message;
    }
    return address == null || key == null ? null : (address, key);
  }

  void _cancelCatalogRequest() {
    final request = _catalogRequest;
    _catalogRequest = null;
    _catalogFetchToken = null;
    _fetchingRevision = null;
    _closeCatalogRequest(request);
  }

  static void _closeCatalogRequest(ModelCatalogRequest? request) {
    try {
      request?.close();
    } catch (_) {
      // 仓库清理异常可能带凭据，不用于界面反馈。
    }
  }

  void _invalidateCatalog() {
    _cancelCatalogRequest();
    _cancelTest();
    _testResult = null;
    _endpointRevision++;
    _catalog = null;
    catalogError = null;
  }

  /// 目录选择器关闭时可取消当前请求，已取得的目录保留供下次打开。
  void cancelCatalogFetch() {
    if (_disposed || _catalogFetchToken == null) return;
    _cancelCatalogRequest();
    // 选择器卸载时框架已锁定，请求立即取消，界面通知推迟到本帧之后。
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  Future<void> fetchModels({bool refresh = false}) async {
    if (_disposed || saving || fetching || (!refresh && hasCatalog)) return;
    if (_headerErrorKind != null) {
      catalogError = headerError;
      notifyListeners();
      return;
    }
    final endpoint = _endpoint();
    if (endpoint == null) {
      catalogError = '检查接口地址和 API Key 后重试。';
      notifyListeners();
      return;
    }
    final revision = _endpointRevision;
    final protocol = _protocol;
    final customKeys = {
      for (final entry in _headers.entries)
        if (entry.value.isNotEmpty) entry.key.toLowerCase(),
    };
    final headers = <String, String>{
      for (final entry in _defaultUserAgent.defaultHeaders.entries)
        if (!customKeys.contains(entry.key.toLowerCase()))
          entry.key: entry.value,
      ..._headers,
    };
    final catalog = repository;
    final token = Object();
    _catalogFetchToken = token;
    _fetchingRevision = revision;
    catalogError = null;
    notifyListeners();
    bool current() =>
        !_disposed &&
        identical(_catalogFetchToken, token) &&
        revision == _endpointRevision;
    ModelCatalogRequest? request;
    try {
      // 通知监听器可能同步修改连接或关闭页面，此时不再发出请求。
      if (!current()) return;
      final Future<List<String>> pending;
      if (catalog is ModelCancellableCatalogRepository) {
        request = (catalog as ModelCancellableCatalogRepository).startModelCatalog(
          baseUrl: endpoint.$1,
          apiKey: endpoint.$2,
          protocol: protocol,
          headers: headers,
        );
        if (current()) {
          _catalogRequest = request;
        } else {
          _closeCatalogRequest(request);
        }
        pending = request.result;
      } else if (catalog is ModelProtocolCatalogRepository) {
        pending = (catalog as ModelProtocolCatalogRepository)
            .fetchModelsForProtocol(
              baseUrl: endpoint.$1,
              apiKey: endpoint.$2,
              protocol: protocol,
              headers: headers,
            );
      } else {
        pending = catalog.fetchModels(
          baseUrl: endpoint.$1,
          apiKey: endpoint.$2,
          headers: headers,
        );
      }
      final items = await pending;
      if (current()) {
        _catalog = List.unmodifiable(items);
      }
    } catch (error) {
      if (current()) {
        catalogError =
            (error is ModelConnectionFailure
                    ? error
                    : const ModelConnectionFailure(
                        ModelConnectionFailureKind.request,
                      ))
                .message;
      }
    } finally {
      if (identical(_catalogRequest, request)) _catalogRequest = null;
      _closeCatalogRequest(request);
      if (current()) {
        _catalogFetchToken = null;
        _fetchingRevision = null;
        notifyListeners();
      }
    }
  }

  Future<ModelConfiguration?> save() async {
    if (_disposed || saving) return null;
    saveError = nameError = null;
    final endpoint = _endpoint();
    String? normalizedName;
    try {
      normalizedName = ModelConfigurationValidation.name(name.text);
    } catch (_) {
      nameError = '填写名称，最多 80 字符。';
    }
    final (timeoutValid, timeoutSeconds) = _parseTimeout();
    if (endpoint == null ||
        normalizedName == null ||
        !timeoutValid ||
        _headerErrorKind != null ||
        _extraBodyErrorKind != null) {
      notifyListeners();
      return null;
    }
    final body = extraBody.text.trim().isEmpty
        ? const <String, Object?>{}
        : _extraBody;
    final provider = ModelProvider(
      id: id,
      name: normalizedName,
      baseUrl: endpoint.$1,
      apiKey: endpoint.$2,
      modelIds: _modelIds,
      headers: _headers,
      extraBody: body,
      protocol: _protocol,
      reasoningEffort: _reasoningEffort,
      thinkingMode: _thinkingMode,
      defaultUserAgent: _defaultUserAgent,
      streaming: _streaming,
      modelStreaming: _modelStreaming,
      modelContextTokens: _modelContextTokens,
      requestTimeoutSeconds: timeoutSeconds,
      maxRetries: _maxRetries,
    );
    final updated = _base.putProvider(provider);
    final selectedTarget = _resolveSaveTarget(updated, provider);
    final draft = updated.select(selectedTarget);
    final input = _input;
    final models = [..._modelIds];
    final bodyText = extraBody.text;
    final savedProtocol = _protocol;
    final savedEffort = _reasoningEffort;
    final savedThinking = _thinkingMode;
    final savedDefaultUserAgent = _defaultUserAgent;
    final savedStreaming = _streaming;
    final savedModelStreaming = Map<String, bool>.of(_modelStreaming);
    final savedModelContextTokens = Map<String, int>.of(_modelContextTokens);
    final savedMaxRetries = _maxRetries;
    final timeoutText = requestTimeout.text;
    _saving = true;
    notifyListeners();
    try {
      ModelConfigurationValidation.check(draft);
      final saved = await repository.commitConfiguration(
        draft,
        expectedRevision: _base.revision,
      );
      if (_disposed) return null;
      _base = saved;
      _target = saved.currentTarget;
      _original = (provider.name, provider.baseUrl, provider.apiKey);
      _originalModels = [...provider.modelIds];
      _originalHeaders = provider.headers;
      _originalExtraBodyText = _formatExtraBody(provider.extraBody);
      _originalProtocol = provider.protocol;
      _originalReasoningEffort = provider.reasoningEffort;
      _originalThinkingMode = provider.thinkingMode;
      _originalDefaultUserAgent = provider.defaultUserAgent;
      _originalStreaming = provider.streaming;
      _originalModelStreaming = Map.unmodifiable(provider.modelStreaming);
      _originalModelContextTokens = Map.unmodifiable(
        provider.modelContextTokens,
      );
      _originalRequestTimeoutText =
          provider.requestTimeoutSeconds?.toString() ?? '';
      _originalMaxRetries = provider.maxRetries;
      if (_input == input &&
          requestTimeout.text == timeoutText &&
          listEquals(models, _modelIds) &&
          extraBody.text == bodyText &&
          _protocol == savedProtocol &&
          _reasoningEffort == savedEffort &&
          _thinkingMode == savedThinking &&
          _defaultUserAgent == savedDefaultUserAgent &&
          _streaming == savedStreaming &&
          _maxRetries == savedMaxRetries &&
          mapEquals(_modelStreaming, savedModelStreaming) &&
          mapEquals(_modelContextTokens, savedModelContextTokens)) {
        _assign(provider);
      }
      conflict = false;
      return saved;
    } catch (error) {
      if (!_disposed) {
        saveError = configurationMessage(error);
        conflict =
            error is ModelConfigurationFailure &&
            error.kind == ModelConfigurationFailureKind.conflict;
      }
      return null;
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  ModelTarget? _resolveSaveTarget(
    ModelConfiguration updated,
    ModelProvider provider,
  ) {
    final current = _target;
    if (current != null && updated.contains(current)) {
      return current;
    }
    // 明确清空当前目标时保留 null；编辑已有供应商且原本已有模型但用户未选中任何模型时，也不自动回填。
    final existingProvider = _base.provider(provider.id);
    final addedFirstModel =
        existingProvider != null &&
        existingProvider.modelIds.isEmpty &&
        provider.modelIds.isNotEmpty;
    if (current == null &&
        (_base.currentTarget != null ||
            (existingProvider != null && !addedFirstModel))) {
      return null;
    }
    if (provider.modelIds.isNotEmpty) {
      return DirectModelTarget(
        ModelReference(
          providerId: provider.id,
          modelId: provider.modelIds.first,
        ),
      );
    }
    for (final item in updated.providers) {
      if (item.modelIds.isNotEmpty) {
        return DirectModelTarget(
          ModelReference(providerId: item.id, modelId: item.modelIds.first),
        );
      }
    }
    for (final group in updated.groups) {
      if (group.members.isNotEmpty) {
        return RoutingModelTarget(group.id);
      }
    }
    return null;
  }

  /// Used only after explicit confirmation to discard the old draft.
  Future<void> reload() async {
    if (_disposed || saving) return;
    _saving = true;
    notifyListeners();
    try {
      final next = await repository.loadConfiguration();
      ModelConfigurationValidation.check(next);
      if (!_disposed) {
        _base = next;
        _assign(next.provider(id));
        saveError = null;
        conflict = false;
      }
    } catch (error) {
      if (!_disposed) saveError = configurationMessage(error, loading: true);
    } finally {
      if (!_disposed) {
        _saving = false;
        notifyListeners();
      }
    }
  }

  /// 用当前草稿发起一次真实请求；无需先保存，地址或密钥变化时作废结果。
  Future<void> testConnection({String? modelId}) async {
    final tester = connectionTester;
    if (_disposed || saving || testing || tester == null) return;
    final model = modelId ?? _modelIds.firstOrNull;
    if (_headerErrorKind != null || _extraBodyErrorKind != null) {
      _testResult = const ModelConnectionTestFailure(
        ModelConnectionTestFailureKind.invalidConnection,
      );
      notifyListeners();
      return;
    }
    final (timeoutValid, timeoutSeconds) = _parseTimeout();
    if (!timeoutValid) {
      _testResult = const ModelConnectionTestFailure(
        ModelConnectionTestFailureKind.invalidConnection,
      );
      notifyListeners();
      return;
    }
    final endpoint = _endpoint();
    if (endpoint == null || model == null) {
      _testResult = ModelConnectionTestFailure(
        model == null
            ? ModelConnectionTestFailureKind.noModel
            : ModelConnectionTestFailureKind.invalidConnection,
      );
      _testModelId = model;
      notifyListeners();
      return;
    }
    final run = tester.start(
      ModelConnection(
        baseUrl: endpoint.$1,
        apiKey: endpoint.$2,
        modelId: model,
        headers: Map<String, String>.of(_headers),
        extraBody: extraBody.text.trim().isEmpty ? const {} : _extraBody,
        protocol: _protocol,
        reasoningEffort: _reasoningEffort,
        thinkingMode: _thinkingMode,
        defaultUserAgent: _defaultUserAgent,
        streaming: isModelStreaming(model),
        requestTimeoutSeconds: timeoutSeconds,
      ),
    );
    _testRun = run;
    _testModelId = model;
    _testResult = null;
    notifyListeners();
    ModelConnectionTestResult? result;
    try {
      result = await run.result;
    } catch (_) {
      result = const ModelConnectionTestFailure(
        ModelConnectionTestFailureKind.request,
      );
    }
    if (_disposed || !identical(_testRun, run)) return;
    _testRun = null;
    _testResult = result;
    notifyListeners();
  }

  void cancelConnectionTest() {
    if (_disposed || !testing) return;
    _cancelTest();
    notifyListeners();
  }

  void _cancelTest() {
    final run = _testRun;
    _testRun = null;
    try {
      run?.cancel();
    } catch (_) {
      // 取消失败不影响编辑，也不向界面暴露底层异常。
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTest();
    _cancelCatalogRequest();
    name.dispose();
    baseUrl.dispose();
    apiKey.dispose();
    extraBody.dispose();
    requestTimeout.dispose();
    super.dispose();
  }
}
