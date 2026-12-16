// 定义 Nyx 原生插件的发布标识、权限租约、宿主端口接口与传输数据结构。
part of 'nyx_plugin_sdk.dart';

/// 已通过宿主校验的包标识。安装即授予清单声明的全部权限，网络不按源限制。
final class NyxPluginRelease {
  /// [grantedPermissions] 与 [networkOrigins] 仅为旧调用方保留，不再参与授权。
  NyxPluginRelease({
    required this.manifest,
    required this.digest,
    @Deprecated('安装即授予全部声明权限') Iterable<String> grantedPermissions = const [],
    @Deprecated('网络默认开放') Iterable<Uri> networkOrigins = const [],
  }) {
    manifest.validate();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const PluginPackageException('digest', '插件包摘要无效');
    }
  }

  final PluginManifestV2 manifest;
  final String digest;

  /// 等同清单声明的权限集合，供展示使用。
  Set<String> get grantedPermissions => manifest.contributions.permissions;

  /// 清单声明依赖的插件 ID；任一依赖未启用时宿主不启动本插件。
  Set<String> get dependencies =>
      manifest.contributions.dependencies.keys.toSet();
}

/// 可信适配器在提交会话变更、启动生成或发出请求前应再次检查此租约。
final class NyxPluginAccess {
  NyxPluginAccess._(this.scope);

  final PluginStateScope scope;
  final _revoked = Completer<void>();
  final _started = Completer<bool>();
  final _revokeListeners = <void Function()>{};

  String get sessionId => scope.sessionId;
  String get pluginId => scope.pluginId;
  String get digest => scope.digest;
  bool get isCurrent => !_revoked.isCompleted;
  Future<void> get revoked => _revoked.future;
  bool _active = false;

  /// 写入所有者须在真正发布点调用，同时校验激活租约和当前请求的取消条件。
  void checkCurrent() => _check();

  /// 为嵌套文档写入附加发布条件，不改变或放宽现有请求的取消条件。
  /// 在父 Zone 中运行检查，允许检查本身再次校验 access 而不会递归。
  Future<T> runWithCurrentCheck<T>(
    void Function() checkCurrent,
    Future<T> Function() operation,
  ) {
    _check();
    checkCurrent();
    final parentZone = Zone.current;
    final parent = parentZone[_requestCurrentZoneKey];
    bool guarded() {
      if (parent is bool Function() && !parent()) return false;
      parentZone.run(checkCurrent);
      return true;
    }

    return runZoned(
      () => _call(operation),
      zoneValues: {_requestCurrentZoneKey: guarded},
    );
  }

  void _check() {
    final requestCurrent = Zone.current[_requestCurrentZoneKey];
    final guardOk = requestCurrent is! bool Function() || requestCurrent();
    if (!isCurrent || !guardOk) {
      if (kDebugMode) {
        if (kDebugMode) {
          debugPrint(
          'NyxImportTrace access stale plugin=${scope.pluginId} '
          'revoked=${!isCurrent} guard=$guardOk '
          'stack=${StackTrace.current.toString().split('\n').take(6).join(' | ')}',
        );
        }
      }
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  Future<T> _call<T>(Future<T> Function() operation) async {
    _check();
    final result = await operation();
    _check();
    return result;
  }

  void _revoke() {
    _active = false;
    if (!_started.isCompleted) _started.complete(false);
    if (!_revoked.isCompleted) _revoked.complete();
    for (final listener in _revokeListeners.toList()) {
      listener();
    }
    _revokeListeners.clear();
  }

  void _activate() {
    _active = true;
    if (!_started.isCompleted) _started.complete(true);
  }
}

/// 应用侧提供的会话适配器。只接收当前会话租约，由各功能所有者处理读写。
abstract interface class NyxPluginHostPorts {
  /// 单键读取只供未实现作用域端口的旧宿主兼容；新宿主统一使用变量写入 owner。
  Future<Object?> readVariable(NyxPluginAccess access, String key);

  /// 单键写入只供未实现作用域端口的旧宿主兼容；新宿主统一使用变量写入 owner。
  Future<void> writeVariable(NyxPluginAccess access, String key, Object? value);

  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
  });
  Future<void> setDraft(NyxPluginAccess access, String text);

  Future<String?> readPrompt(NyxPluginAccess access, String key);

  /// 以会话与插件为命名空间；null 删除片段，租约撤销时移除其运行态片段。
  Future<void> setPrompt(NyxPluginAccess access, String key, String? text);

  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  );
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  );

  /// 走宿主的生成入口和确认策略，并将会话切换纳入取消检查。
  Future<String?> generate(NyxPluginAccess access, String prompt);

  /// 只返回 access.digest 对应已校验包的资产，升级后仍能读取保留的上一版。
  Future<List<int>> readAsset(NyxPluginAccess access, String relativePath);

  /// 只发送到指定 HTTPS 地址，不跟随重定向，不附带应用凭据。
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  );
}

abstract interface class NyxPluginTokenPorts {
  Future<int> countPluginTokens(NyxPluginAccess access, String text);
}

abstract interface class NyxPluginChatSendPorts {
  Future<bool> sendMessage(NyxPluginAccess access, String text);
}

abstract interface class NyxPluginTurnPorts {
  Future<NyxPluginTurnContext?> readTurnContext(NyxPluginAccess access);
}

/// 可选的同步动作快照端口；来源身份由可信宿主在启动动作前固定。
abstract interface class NyxPluginActionContextPorts {
  Map<String, Object?> captureActionContext(
    NyxPluginAccess access,
    Map<String, Object?> contextData,
  );
}

/// 原生表格能力的可选扩展；宿主负责呈现审阅，并在批准后按原修订号提交。
abstract interface class NyxPluginTableReviewPorts {
  Future<TableDocument?> tableSnapshot(NyxPluginAccess access, String table);
  Future<void> openTables(NyxPluginAccess access);
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  );
}

/// 可选的按作用域变量端口；旧 NyxPluginHostPorts 实现无需变更。
abstract interface class NyxPluginScopedVariablePorts {
  /// chat 返回与单键入口一致的存储值，不混入派生投影。
  /// message/swipe 指向宿主绑定的当前楼层及选中回复；缺少绑定时必须拒绝。
  /// global/character 数据的实际存储范围由宿主负责，不得降级到 chat。
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  );
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  );
}

/// 按稳定消息身份访问当前候选的消息变量，避免把脚本调用错误绑定到最后一条消息。
abstract interface class NyxPluginMessageVariablePorts {
  Future<Map<String, Object?>> readMessageVariables(
    NyxPluginAccess access,
    String messageId, {
    int? swipeIndex,
  });
  Future<void> replaceMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> values, {
    int? swipeIndex,
  });
  Future<void> mutateMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    int? swipeIndex,
  });
}

/// 可选的会话变量原子读改写端口：从最新存储值读取、同步变换并提交。
abstract interface class NyxPluginChatVariableMutationPort {
  /// 需要变量读写授权；宿主基于同步变换结果构建候选，再持原会话租约保存。
  Future<void> mutateChatVariables(
    NyxPluginAccess access,
    Map<String, Object?> Function(Map<String, Object?> current) mutate,
  );
}

/// 可选的作用域级原子 RMW；宿主必须在同一 revision 下完成读、同步变换与提交。
abstract interface class NyxPluginScopedVariableMutationPort {
  Future<void> mutateScopeVariables(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate,
  );
}

/// 异步脚本计算使用的固定 owner 快照；提交由宿主原有写入队列与 CAS 执行。
final class NyxPluginVariableTransaction {
  NyxPluginVariableTransaction({
    required Map<String, Object?> values,
    required this._commit,
  }) : values = VariableValues(values).entries;

  final Map<String, Object?> values;
  final Future<void> Function(
    Map<String, Object?> values,
    void Function() checkCurrent,
  )
  _commit;

  Future<void> commit(
    Map<String, Object?> values, {
    required void Function() checkCurrent,
  }) => _commit(VariableValues(values).entries, checkCurrent);
}

/// 异步回调不能占用变量队列；宿主在读取时固定作用域 owner 与提交版本。
abstract interface class NyxPluginVariableTransactionPorts {
  Future<NyxPluginVariableTransaction> captureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  );
}

/// 可选的稳定消息 ID 写端口。
abstract interface class NyxPluginExtendedChatPorts {
  /// 宿主应按租约限定会话，并在持久化前检查租约、实际楼层和 swipe 范围。
  Future<NyxPluginMessage> insertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  });
  Future<NyxPluginMessage> updateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  );
  Future<void> deleteMessage(NyxPluginAccess access, String messageId);
  Future<void> setMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  );
  Future<void> selectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  );
  Future<void> addSwipe(NyxPluginAccess access, String messageId, String text);
}

/// Nyx 宿主公开的角色库端口；DTO 由插件协议层映射，写入由宿主 owner 完成。
abstract interface class NyxPluginCharacterPorts {
  bool get characterOwnerAvailable;

  Future<List<Map<String, Object?>>> listCharacters(NyxPluginAccess access);
  Future<Map<String, Object?>> getCharacter(
    NyxPluginAccess access,
    String idOrName,
  );
  Future<Map<String, Object?>> createCharacter(
    NyxPluginAccess access,
    String name,
    Map<String, Object?> character,
  );
  Future<Map<String, Object?>> updateCharacter(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> character,
  );
  Future<bool> deleteCharacter(
    NyxPluginAccess access,
    String idOrName, {
    bool deleteChats = false,
  });
  Future<Map<String, Object?>> importCharacter(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  );
}

/// Nyx 宿主公开的模型发现端口，凭据只在当前请求内传递。
abstract interface class NyxPluginModelPorts {
  Future<List<String>> listModels(
    NyxPluginAccess access, {
    required String baseUrl,
    required String apiKey,
  });
}

/// Nyx 宿主公开的已显示消息投影端口。
abstract interface class NyxPluginDisplayPorts {
  Future<Map<String, Object?>> readDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  );
}

/// Nyx 宿主公开的角色脚本树读写端口。
abstract interface class NyxPluginScriptPorts {
  bool get scriptOwnerAvailable;

  Future<Map<String, Object?>> readScript(
    NyxPluginAccess access,
    String scriptId,
  );
  Future<Map<String, Object?>> replaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  );
}

final class NyxPluginCharacters {
  NyxPluginCharacters._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;

  NyxPluginCharacterPorts get _owner => _ports is NyxPluginCharacterPorts
      ? _ports as NyxPluginCharacterPorts
      : (throw UnsupportedError('宿主未提供角色端口'));

  Future<List<Map<String, Object?>>> list() async {
    _access._check();
    return _access._call(() => _owner.listCharacters(_access));
  }

  Future<Map<String, Object?>> get(String idOrName) async {
    _access._check();
    return _access._call(() => _owner.getCharacter(_access, idOrName));
  }

  Future<Map<String, Object?>> create(
    String name,
    Map<String, Object?> character,
  ) => _access._call(() => _owner.createCharacter(_access, name, character));

  Future<Map<String, Object?>> update(
    String idOrName,
    Map<String, Object?> character,
  ) =>
      _access._call(() => _owner.updateCharacter(_access, idOrName, character));

  Future<bool> delete(String idOrName, {bool deleteChats = false}) =>
      _access._call(
        () =>
            _owner.deleteCharacter(_access, idOrName, deleteChats: deleteChats),
      );

  Future<Map<String, Object?>> import(String name, List<int> bytes) =>
      _access._call(() => _owner.importCharacter(_access, name, bytes));
}

final class NyxPluginModels {
  NyxPluginModels._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  Future<List<String>> list({required String baseUrl, required String apiKey}) {
    final owner = _ports is NyxPluginModelPorts
        ? _ports as NyxPluginModelPorts
        : (throw UnsupportedError('宿主未提供模型端口'));
    return _access._call(
      () => owner.listModels(_access, baseUrl: baseUrl, apiKey: apiKey),
    );
  }
}

final class NyxPluginDisplay {
  NyxPluginDisplay._(this._access, this._ports, Iterable<String> permissions)
    : _permissions = Set.unmodifiable(permissions);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Set<String> _permissions;
  Future<Map<String, Object?>> message(int index) {
    final owner = _ports is NyxPluginDisplayPorts
        ? _ports as NyxPluginDisplayPorts
        : (throw UnsupportedError('宿主未提供显示投影端口'));
    return _access._call(() => owner.readDisplayedMessage(_access, index));
  }
}

final class NyxPluginScripts {
  NyxPluginScripts._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  NyxPluginScriptPorts get _owner => _ports is NyxPluginScriptPorts
      ? _ports as NyxPluginScriptPorts
      : (throw UnsupportedError('宿主未提供脚本端口'));
  Future<Map<String, Object?>> read(String scriptId) =>
      _access._call(() => _owner.readScript(_access, scriptId));
  Future<Map<String, Object?>> replace(String scriptId, List<Object?> trees) =>
      _access._call(() => _owner.replaceScriptTrees(_access, scriptId, trees));
}

final class NyxPromptInjection {
  NyxPromptInjection({
    required this.key,
    required this.content,
    this.role = 'system',
    this.position = NyxPromptPosition.beforePrompt,
    this.depth = 0,
    this.order = 0,
    this.ephemeral = true,
    this.sourcePluginId,
  }) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(key) ||
        !const {'system', 'user', 'assistant'}.contains(role) ||
        depth < 0 ||
        order < -1000000 ||
        order > 1000000) {
      throw ArgumentError('提示词注入参数无效');
    }
  }
  final String key;
  final String content;
  final String role;
  final NyxPromptPosition position;
  final int depth;
  final int order;
  final bool ephemeral;
  final String? sourcePluginId;
}

enum NyxPromptPosition {
  beforePrompt,
  afterPrompt,
  inChat,
  examplesTop,
  examplesBottom,
}

/// 可选的结构化提示词宿主；按 access 的插件和会话隔离，撤销租约时移除。
abstract interface class NyxPluginPromptPorts {
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  );
  Future<void> uninjectPrompt(NyxPluginAccess access, String key);
}

final class NyxRawGenerationRequest {
  NyxRawGenerationRequest({
    this.systemPrompt,
    Iterable<NyxPluginMessage> messages = const [],
    this.stream = false,
    this.cancellationToken,
    this.conversationIdentity,
    this.onTextDelta,
    this.onReasoningDelta,
    this.maxTokens,
    Map<String, Object?>? jsonSchema,
    Iterable<Map<String, Object?>> tools = const [],
    Object? toolChoice,
  }) : options = NyxGenerationOptions(
         jsonSchema: jsonSchema,
         tools: tools,
         toolChoice: toolChoice,
       ),
       messages = List.unmodifiable([
         for (final message in messages)
           NyxPluginMessage(
             id: message.id,
             role: message.role,
             text: message.text,
             swipeIndex: message.swipeIndex,
             hidden: message.hidden,
             swipes: List.unmodifiable(message.swipes),
             toolCalls: List.unmodifiable([
               for (final call in message.toolCalls)
                 _freezeGenerationValue(call) as Map<String, Object?>,
             ]),
             toolCallId: message.toolCallId,
             toolName: message.toolName,
             providerParts: List.unmodifiable([
               for (final part in message.providerParts)
                 _freezeGenerationValue(part) as Map<String, Object?>,
             ]),
           ),
       ]) {
    final tokenLimit = maxTokens;
    if (tokenLimit != null && tokenLimit < 1) {
      throw ArgumentError('Raw generation 请求超出范围');
    }
    for (final message in this.messages) {
      NyxPluginChat._validateMessage(message);
    }
  }
  final String? systemPrompt;
  final List<NyxPluginMessage> messages;
  final bool stream;
  final NyxPluginCancellationToken? cancellationToken;

  /// 可信宿主用作弱引用连接锚点，不经脚本序列化或持久化。
  final Object? conversationIdentity;

  /// 详细生成的可等待增量观察器；等待期间仍受宿主租约与取消约束。
  final FutureOr<void> Function(String delta)? onTextDelta;
  final FutureOr<void> Function(String delta)? onReasoningDelta;
  final int? maxTokens;
  final NyxGenerationOptions options;
}

/// 详情接口保留正文、推理、工具调用、原始响应块及结束原因。
final class NyxGenerationResult {
  NyxGenerationResult({
    required this.text,
    this.reasoning = '',
    Iterable<Map<String, Object?>> toolCalls = const [],
    Iterable<Map<String, Object?>> providerParts = const [],
    this.finishReason,
    Object? json,
  }) : toolCalls = List.unmodifiable([
         for (final call in toolCalls)
           _freezeGenerationValue(call) as Map<String, Object?>,
       ]),
       providerParts = List.unmodifiable([
         for (final part in providerParts)
           _freezeGenerationValue(part) as Map<String, Object?>,
       ]),
       json = _freezeGenerationValue(json);
  final String text;
  final String reasoning;
  final List<Map<String, Object?>> toolCalls;

  /// 原样回填到同一服务商的 assistant 消息，保留签名及响应块顺序。
  final List<Map<String, Object?>> providerParts;
  final String? finishReason;
  final Object? json;
  Map<String, Object?> toJson() => {
    'text': text,
    'reasoning': reasoning,
    'tool_calls': toolCalls,
    'provider_parts': providerParts,
    'finish_reason': finishReason,
    'json': json,
  };
}

Object? _freezeGenerationValue(Object? value, [int depth = 0]) {
  if (depth > 64) throw ArgumentError('生成结果嵌套过深');
  if (value is Map<String, Object?>) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries)
        entry.key: _freezeGenerationValue(entry.value, depth + 1),
    });
  }
  if (value is List) {
    return List<Object?>.unmodifiable([
      for (final item in value) _freezeGenerationValue(item, depth + 1),
    ]);
  }
  if (value == null ||
      value is String ||
      value is bool ||
      value is num && value.isFinite) {
    return value;
  }
  throw ArgumentError('生成结果必须是 JSON');
}

abstract interface class NyxPluginDetailedGenerationPorts {
  Future<NyxGenerationResult?> requestRawDetailed(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  );
}

abstract interface class NyxPluginSessionGenerationPorts {
  Future<String?> requestSession(
    NyxPluginAccess access,
    String prompt, {
    int? maxChatHistory,
  });
}

final class NyxPluginCancellationToken {
  final Completer<void> _cancelled = Completer<void>();
  final _listeners = <void Function()>{};
  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;
  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }
}

abstract interface class NyxPluginRawGenerationPorts {
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  );
  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  );
}

final class NyxPluginResourceSnapshot {
  NyxPluginResourceSnapshot({
    Iterable<Map<String, Object?>> worldbookEntries = const [],
    Map<String, Object?> regexState = const {},
  }) : worldbookEntries = List.unmodifiable([
         for (final entry in worldbookEntries)
           _resourceMap(entry, maxBytes: null),
       ]),
       regexState = _resourceMap(regexState, maxBytes: null);
  final List<Map<String, Object?>> worldbookEntries;
  final Map<String, Object?> regexState;
}

abstract interface class NyxPluginResourcePorts {
  Future<NyxPluginResourceSnapshot> readResources(NyxPluginAccess access);

  /// 只申请当前会话资源覆盖；不得修改工坊共享资源或全局默认值。
  /// 提交前复查 access.isCurrent，并按会话写入队列持久化。
  Future<void> requestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  );
}

final class NyxPluginCommand {
  NyxPluginCommand({
    required this.name,
    required this.description,
    Map<String, String> parameters = const {},
    required this.action,
  }) : parameters = Map.unmodifiable(parameters) {
    if (!RegExp(r'^[a-z][a-z0-9_.-]{0,63}$').hasMatch(name) ||
        description.trim().isEmpty ||
        description.length > 240 ||
        this.parameters.length > 16 ||
        this.parameters.keys.any(
          (key) => !RegExp(r'^[a-z][a-zA-Z0-9_]{0,31}$').hasMatch(key),
        )) {
      throw ArgumentError('插件命令定义无效');
    }
  }
  final String name;
  final String description;
  final Map<String, String> parameters;
  final FutureOr<void> Function(Map<String, Object?> arguments) action;
}

final class NyxPluginMessage {
  const NyxPluginMessage({
    required this.id,
    required this.role,
    required this.text,
    this.swipeIndex = 0,
    this.hidden = false,
    this.swipes = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.providerParts = const [],
  });

  final String id;
  final String role;
  final String text;
  final int swipeIndex;
  final bool hidden;
  final List<String> swipes;
  final List<Map<String, Object?>> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final List<Map<String, Object?>> providerParts;
}

enum NyxPluginHttpMethod { get, post, put, patch, delete, head, options }

final class NyxPluginNetworkRequest {
  const NyxPluginNetworkRequest({
    required this.uri,
    this.method = NyxPluginHttpMethod.get,
    this.headers = const {},
    this.body,
    this.cancellationToken,
  });

  final Uri uri;
  final NyxPluginHttpMethod method;

  /// 显式插件凭据；宿主不会补入应用模型连接的密钥或 Cookie。
  final Map<String, String> headers;
  final String? body;
  final NyxPluginCancellationToken? cancellationToken;
}

final class NyxPluginNetworkResponse {
  const NyxPluginNetworkResponse({
    required this.statusCode,
    required this.body,
    this.headers = const {},
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

Uri _httpsOrigin(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const PluginPackageException('network', '插件请求需要合法的 HTTPS 地址');
  }
  return Uri(scheme: 'https', host: uri.host, port: uri.port);
}

/// 初始化期间可读取、订阅及注册槽位；写入和请求应由启动后的事件或用户动作触发。
typedef NyxPluginEntrypoint = FutureOr<void> Function(
  NyxPluginRelease release,
  NyxPluginHostContext context,
);

