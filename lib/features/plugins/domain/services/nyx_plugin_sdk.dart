// 定义 Nyx 原生插件的会话宿主端口、权限租约与槽位运行时注册表。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';

import '../extensions/nyx_plugin_extensions.dart';
import '../models/plugin_abi_v2.dart';
import '../models/nyx_generation_options.dart';
export '../models/nyx_generation_options.dart';
import '../models/plugin_package.dart';
import '../repositories/plugin_session_state_repository.dart';
import 'nyx_event_bus.dart';
import 'plugin_prompt_injection_ledger.dart';
import 'plugin_domain_extension_bindings.dart';
import 'plugin_interaction_service.dart';
import 'nyx_tool_schema.dart';
export 'plugin_interaction_service.dart';

part 'nyx_plugin_interactions.dart';
part '../models/nyx_plugin_peer.dart';
part 'nyx_plugin_peers.dart';
part 'nyx_plugin_macros.dart';
part 'nyx_plugin_records.dart';
part 'nyx_plugin_resources.dart';
part 'nyx_plugin_tools.dart';
part 'nyx_plugin_agent.dart';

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

  void _check() {
    if (!isCurrent) {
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
    if (isCurrent) _revoked.complete();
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

final class NyxPromptInjection {
  NyxPromptInjection({
    required this.key,
    required this.content,
    this.role = 'system',
    this.position = NyxPromptPosition.beforePrompt,
    this.depth = 0,
    this.order = 0,
    this.ephemeral = true,
  }) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(key) ||
        content.length > 65536 ||
        !const {'system', 'user', 'assistant'}.contains(role) ||
        depth < 0 ||
        depth > 1024 ||
        order < -100000 ||
        order > 100000) {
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
}

enum NyxPromptPosition { beforePrompt, afterPrompt, inChat }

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
    if ((systemPrompt?.length ?? 0) > 65536 ||
        this.messages.length > 1024 ||
        this.messages.any((m) => m.text.length > 65536) ||
        this.messages.fold<int>(
              systemPrompt?.length ?? 0,
              (size, m) => size + m.text.length,
            ) >
            262144 ||
        (tokenLimit != null && (tokenLimit < 1 || tokenLimit > 32768))) {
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
  }) : worldbookEntries = List.unmodifiable(worldbookEntries.map(_copyValue)),
       regexState = Map.unmodifiable(
         Map<String, Object?>.from(_copyValue(regexState) as Map),
       );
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

/// 提供 nyx.* API。宿主暂停、替换插件或关闭会话后，旧上下文不能继续使用。
final class NyxPluginHostContext {
  NyxPluginHostContext._({
    required this.release,
    required NyxPluginAccess access,
    required NyxPluginRuntimeRegistry runtime,
    required _RuntimePlugin entry,
  }) : _access = access {
    final ports = runtime._ports;
    final _GuardedHost call = _call;
    events = NyxPluginEvents._(this, runtime._eventBus);
    variables = NyxPluginVariables._(access, ports);
    chat = NyxPluginChat._(
      access,
      ports,
      (limit) => call(
        'chat.read',
        () async => List.unmodifiable([
          for (final message in await ports.readMessages(access, limit: limit))
            _copyMessage(message),
        ]),
      ),
      (text) => _write('chat.write', () => ports.setDraft(access, text)),
    );
    prompt = NyxPluginPrompt._(
      access,
      ports,
      ports is NyxPluginPromptLedgerPorts
          ? (ports as NyxPluginPromptLedgerPorts).promptInjectionLedger
          : null,
      (key) => call('prompt.read', () => ports.readPrompt(access, key)),
      (key, text) =>
          _write('prompt.write', () => ports.setPrompt(access, key, text)),
    );
    tables = NyxPluginTables._(
      (table) => call(
        'tables.read',
        () async => _copyRows(await ports.readTable(access, table)),
      ),
      (table, rows) => _write(
        'tables.write',
        () => ports.replaceTable(access, table, _copyRows(rows)),
      ),
      (table) => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格审阅能力');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).tableSnapshot(
          access,
          table,
        );
      }),
      () => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格管理入口');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).openTables(access);
      }),
      (draft) => _write('tables.write', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts ||
            draft.sessionId != sessionId) {
          throw StateError('表格审阅宿主或会话无效');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).reviewTableDraft(
          access,
          draft,
        );
      }),
    );
    storage = NyxPluginStorage._(this, runtime._stateRepository);
    generation = NyxPluginGeneration._(
      this,
      access,
      ports,
      (text) => _write('chat.generate', () => ports.generate(access, text)),
    );
    resources = NyxPluginResources._(access, ports);
    commands = NyxPluginCommands._(
      access,
      entry,
      () => runtime._starting.contains(entry),
    );
    files = NyxPluginFiles._(
      (path) => call(
        'files.read',
        () async => List.unmodifiable(await ports.readAsset(access, path)),
      ),
    );
    network = NyxPluginNetwork._(
      (request) => _write('network.request', () async {
        _httpsOrigin(request.uri);
        if (request.cancellationToken?.isCancelled ?? false) {
          throw const NyxPluginRpcException('cancelled');
        }
        final result = await ports.sendNetwork(access, request);
        if (request.cancellationToken?.isCancelled ?? false) {
          throw const NyxPluginRpcException('cancelled');
        }
        return result;
      }),
    );
    settings = NyxPluginSettings._(this, runtime._stateRepository);
    ui = NyxPluginUi._(this, runtime, entry);
    extensions = NyxPluginExtensionPoints._(this, runtime, entry);
    macros = NyxPluginMacros._(this);
    records = NyxPluginRecords._(this, runtime._stateRepository);
    plugins = NyxPluginPeers._(this, runtime, entry);
    tools = NyxPluginTools._(this);
  }

  static const abiVersion = PluginManifestV2.currentAbiVersion;

  final NyxPluginRelease release;
  final NyxPluginAccess _access;
  String get pluginId => _access.pluginId;
  String get sessionId => _access.sessionId;
  bool get isCurrent => _access.isCurrent;
  Future<void> get revoked => _access.revoked;

  late final NyxPluginEvents events;
  late final NyxPluginVariables variables;
  late final NyxPluginChat chat;
  late final NyxPluginPrompt prompt;
  late final NyxPluginTables tables;
  late final NyxPluginStorage storage;
  late final NyxPluginGeneration generation;
  late final NyxPluginFiles files;
  late final NyxPluginNetwork network;
  late final NyxPluginSettings settings;
  late final NyxPluginUi ui;
  late final NyxPluginResources resources;
  late final NyxPluginCommands commands;
  late final NyxPluginExtensionPoints extensions;
  late final NyxPluginPeers plugins;
  late final NyxPluginMacros macros;
  late final NyxPluginRecords records;
  late final NyxPluginTools tools;

  /// 权限全开后只校验会话租约，[permission] 保留为调用点标注。
  void _require(String permission) => _access._check();

  void _requireActive() {
    _access._check();
    if (!_access._active) throw StateError('插件尚未激活');
  }

  Future<T> _call<T>(String permission, Future<T> Function() operation) async {
    _require(permission);
    return _access._call(operation);
  }

  Future<T> _write<T>(String permission, Future<T> Function() operation) async {
    _requireActive();
    return _call(permission, operation);
  }
}

typedef _GuardedHost = Future<T> Function<T>(
  String permission,
  Future<T> Function() operation,
);

List<Map<String, Object?>> _copyRows(List<Map<String, Object?>> rows) =>
    List.unmodifiable(rows.map((row) => VariableValues(row).entries));

Object? _copyValue(Object? value) =>
    VariableValues({'value': value}).entries['value'];

final class NyxPluginEvents {
  NyxPluginEvents._(this._host, this._bus);

  final NyxPluginHostContext _host;
  final NyxEventBus _bus;
  final _subscriptions = <void Function()>{};

  Stream<NyxEventRecord> subscribe(String topic, {int? fromCursor}) {
    _host._require('events.subscribe');
    late final StreamController<NyxEventRecord> controller;
    StreamSubscription<NyxEventRecord>? subscription;

    void stop() {
      _subscriptions.remove(stop);
      final current = subscription;
      subscription = null;
      if (current != null) unawaited(current.cancel());
      if (!controller.isClosed) unawaited(controller.close());
    }

    controller = StreamController<NyxEventRecord>(
      onListen: () {
        _subscriptions.add(stop);
        void connect() {
          if (controller.isClosed || !_host._access.isCurrent) {
            stop();
            return;
          }
          subscription = _bus
              .subscribe(
                topic,
                fromCursor: fromCursor,
                sessionId: _host.sessionId,
              )
              .listen(
                controller.add,
                onError: controller.addError,
                onDone: stop,
              );
          if (controller.isPaused) subscription!.pause();
        }

        if (_host._access._active) {
          connect();
        } else {
          unawaited(
            _host._access._started.future.then((started) {
              if (started) {
                connect();
              } else {
                stop();
              }
            }),
          );
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: stop,
    );
    return controller.stream.where((_) => _host._access.isCurrent);
  }

  NyxEventRecord publish(
    String topic, [
    Map<String, Object?> payload = const {},
  ]) {
    _host._requireActive();
    _host._require('events.publish');
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(topic)) {
      throw ArgumentError.value(topic, 'topic');
    }
    return _bus.publish(
      'plugin.${_host.pluginId}.$topic',
      _host.sessionId,
      VariableValues(payload).entries,
    );
  }

  void _revoke() {
    for (final stop in _subscriptions.toList()) {
      stop();
    }
  }
}

enum NyxVariableScope { global, character, chat, message, swipe }

/// 旧宿主保留 SDK 写队列；原子宿主自行发布，只在同步变换期间拒绝重入。
final _variableQueues = Expando<_SdkVariableQueue>();
final _chatQueues = Expando<_SdkMutationQueue>();
final _resourceQueues = Expando<_SdkMutationQueue>();

final class _SdkMutationQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() operation) {
    final prior = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      try {
        await prior;
        return await operation();
      } finally {
        done.complete();
      }
    }();
  }
}

/// Zone 标记只在本次操作完成前有效，延后触发的回调仍可正常排队。
final class _SdkVariableQueue {
  final _queue = _SdkMutationQueue();
  bool _transforming = false;

  void _checkTransform() {
    if (_transforming) {
      throw StateError('变量变换回调不可重入同一宿主的变量 API');
    }
  }

  T transform<T>(T Function() operation) {
    _checkTransform();
    _transforming = true;
    try {
      return operation();
    } finally {
      _transforming = false;
    }
  }

  /// 原子宿主仍按宿主顺序串行提交；同步变换回调内的 SDK 再入会立即拒绝，
  /// 不会等待当前保存完成后再自等。
  Future<T> runAtomic<T>(Future<T> Function() operation) => run(operation);

  Future<T> run<T>(Future<T> Function() operation) {
    _checkTransform();
    final running = Zone.current[this];
    if (running is _VariableQueueTurn && running.active) {
      throw StateError('变量操作不可在同一宿主的变量回调内重入');
    }
    return _queue.run(() async {
      final turn = _VariableQueueTurn();
      try {
        return await runZoned<Future<T>>(operation, zoneValues: {this: turn});
      } finally {
        turn.active = false;
      }
    });
  }
}

final class _VariableQueueTurn {
  bool active = true;
}

final class NyxPluginVariables {
  NyxPluginVariables._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  _SdkVariableQueue get _queue =>
      _variableQueues[_ports] ??= _SdkVariableQueue();

  /// 与 readScope(chat) 一样读取存储值，不把 MVU 投影当成可写基础值。
  Future<Object?> read(String key) {
    VariableValues.checkKey(key);
    return _run('variables.read', () async {
      final ports = _ports;
      final value = ports is NyxPluginScopedVariablePorts
          ? (await (ports as NyxPluginScopedVariablePorts).readScope(
              _access,
              NyxVariableScope.chat,
            ))[key]
          : await ports.readVariable(_access, key);
      return _copyValue(value);
    });
  }

  /// null 是单键值；删除键使用 patchScope(chat, {key: null})。
  Future<void> write(String key, Object? value) {
    VariableValues.checkKey(key);
    final snapshot = _copyValue(value);
    return _run(
      'variables.write',
      () => _ports.writeVariable(_access, key, snapshot),
      write: true,
    );
  }

  NyxPluginScopedVariablePorts get _scoped =>
      _ports is NyxPluginScopedVariablePorts
      ? _ports as NyxPluginScopedVariablePorts
      : throw UnsupportedError('宿主尚未提供多作用域变量能力');

  Future<Map<String, Object?>> readScope(NyxVariableScope scope) => _run(
    'variables.read',
    () async => _copyMap(await _scoped.readScope(_access, scope)),
  );

  Future<void> replaceScope(
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) => _guarded(() {
    _requirePermission('variables.write');
    final snapshot = _copyMap(values);
    return _mutateScope(scope, (_) => snapshot, readCurrent: false);
  });

  /// 顶层 null 表示删除该键；其余值按 JSON 数据深拷贝后写入。
  Future<void> patchScope(NyxVariableScope scope, Map<String, Object?> patch) =>
      _guarded(() {
        _requirePermission('variables.write');
        final snapshot = _copyMap(patch);
        return _mutateScope(scope, (current) {
          for (final entry in snapshot.entries) {
            if (entry.value == null) {
              current.remove(entry.key);
            } else {
              current[entry.key] = entry.value;
            }
          }
          return current;
        });
      });

  /// 回调仅同步变换传入的可变副本，不得重入同一宿主的变量 API。
  /// 同宿主 SDK 调用按顺序完成；chat 的同步提交由可选原子端口提供。
  Future<void> updateVariablesWith(
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) update,
  ) => _guarded(
    () => _mutateScope(
      scope,
      (current) => _copyMap(update(_mutableMap(current))),
    ),
  );

  /// 回调在队列外执行；读取时固定 owner，提交时校验取消、租约与版本。
  Future<void> updateVariablesAsync(
    NyxVariableScope scope,
    Future<Map<String, Object?>> Function(Map<String, Object?> current)
    update, {
    void Function()? checkCurrent,
  }) => _guarded(() async {
    void check() {
      _requirePermission('variables.write');
      _requirePermission('variables.read');
      _requireActiveAccess(_access);
      checkCurrent?.call();
    }

    check();
    final ports = _ports;
    if (ports is! NyxPluginVariableTransactionPorts) {
      throw UnsupportedError('宿主尚未提供固定作用域的异步变量事务');
    }
    final transaction = await _queue.run(
      () => _access._call(() async {
        check();
        final snapshot = await (ports as NyxPluginVariableTransactionPorts)
            .captureVariableTransaction(_access, scope);
        check();
        return snapshot;
      }),
    );
    // 脚本可以在回调中重入 readScope；不能持有它等待的变量队列。
    final next = _copyMap(await update(_mutableMap(transaction.values)));
    check();
    await _queue.run(
      () => _access._call(() async {
        check();
        await transaction.commit(next, checkCurrent: check);
      }),
    );
  });

  Future<void> _mutateScope(
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?>) mutate, {
    bool readCurrent = true,
  }) {
    void requireAccess() {
      _requirePermission('variables.write');
      if (readCurrent) _requirePermission('variables.read');
      _requireActiveAccess(_access);
    }

    requireAccess();
    final queue = _queue;
    Future<void> operation() async {
      requireAccess();
      await _access._call(() async {
        Map<String, Object?> transform(Map<String, Object?> current) =>
            queue.transform(() {
              requireAccess();
              final next = _copyMap(mutate(_copyMap(current)));
              requireAccess();
              return next;
            });

        final ports = _ports;
        if (readCurrent &&
            scope == NyxVariableScope.chat &&
            ports is NyxPluginChatVariableMutationPort) {
          await (ports as NyxPluginChatVariableMutationPort)
              .mutateChatVariables(_access, transform);
          return;
        }
        if (readCurrent && ports is NyxPluginScopedVariableMutationPort) {
          await (ports as NyxPluginScopedVariableMutationPort)
              .mutateScopeVariables(_access, scope, transform);
          return;
        }
        final scoped = _scoped;
        final current = readCurrent
            ? await scoped.readScope(_access, scope)
            : <String, Object?>{};
        await scoped.replaceScope(_access, scope, transform(current));
      });
    }

    // Queue whole RMW transactions, but keep the callback itself synchronous and
    // reject re-entry before enqueueing; persistence holds no transformation lock.
    return queue.run(operation);
  }

  /// 入口校验与输入复制的错误统一经返回的 Future 交付。
  static Future<T> _guarded<T>(Future<T> Function() start) {
    try {
      return start();
    } on Object catch (error, stackTrace) {
      return Future<T>.error(error, stackTrace);
    }
  }

  Future<T> _run<T>(
    String permission,
    Future<T> Function() operation, {
    bool write = false,
  }) => _guarded(() => _runChecked(permission, operation, write: write));

  Future<T> _runChecked<T>(
    String permission,
    Future<T> Function() operation, {
    bool write = false,
  }) {
    void requireAccess() {
      _requirePermission(permission);
      if (write) _requireActiveAccess(_access);
    }

    requireAccess();
    final queue = _queue;
    Future<T> call() {
      requireAccess();
      return _access._call(operation);
    }

    if (write) return queue.run(call);
    return _ports is NyxPluginChatVariableMutationPort ||
            _ports is NyxPluginScopedVariableMutationPort
        ? queue.runAtomic(call)
        : queue.run(call);
  }

  void _requirePermission(String id) {
    _access._check();
  }
}

final class NyxPluginChat {
  NyxPluginChat._(this._access, this._ports, this._read, this.setDraft);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Future<List<NyxPluginMessage>> Function(int limit) _read;
  final Future<void> Function(String text) setDraft;
  NyxPluginExtendedChatPorts get _extended =>
      _ports is NyxPluginExtendedChatPorts
      ? _ports as NyxPluginExtendedChatPorts
      : throw UnsupportedError('宿主尚未提供消息编辑能力');
  Future<List<NyxPluginMessage>> readMessages({int limit = 100}) =>
      _read(RangeError.checkValueInInterval(limit, 1, 1024, 'limit'));

  Future<NyxPluginMessage> insertMessage(
    NyxPluginMessage message, {
    int? beforeIndex,
  }) async {
    _require();
    _validateMessage(message);
    final snapshot = _copyMessage(message);
    if (beforeIndex != null) {
      RangeError.checkValueInInterval(beforeIndex, 0, 1024, 'beforeIndex');
    }
    return _write(
      () => _extended
          .insertMessage(_access, snapshot, beforeIndex: beforeIndex)
          .then(_copyMessage),
    );
  }

  Future<NyxPluginMessage> updateMessage(
    String messageId,
    NyxPluginMessage message,
  ) async {
    _require();
    _checkId(messageId);
    _validateMessage(message);
    if (message.id != messageId) {
      throw ArgumentError.value(message.id, 'message.id', '稳定 messageId 不可更改');
    }
    final snapshot = _copyMessage(message);
    return _write(
      () => _extended
          .updateMessage(_access, messageId, snapshot)
          .then(_copyMessage),
    );
  }

  Future<void> deleteMessage(String messageId) => _write(() {
    _checkId(messageId);
    return _extended.deleteMessage(_access, messageId);
  });
  Future<void> setMessageHidden(String messageId, bool hidden) => _write(() {
    _checkId(messageId);
    return _extended.setMessageHidden(_access, messageId, hidden);
  });
  Future<void> selectSwipe(String messageId, int swipeIndex) => _write(() {
    _checkId(messageId);
    RangeError.checkValueInInterval(swipeIndex, 0, 63, 'swipeIndex');
    return _extended.selectSwipe(_access, messageId, swipeIndex);
  });
  Future<void> addSwipe(String messageId, String text) => _write(() {
    _checkId(messageId);
    if (text.length > 65536) throw ArgumentError('swipe text too long');
    return _extended.addSwipe(_access, messageId, text);
  });

  Future<T> _write<T>(Future<T> Function() operation) async {
    _require();
    return (_chatQueues[_ports] ??= _SdkMutationQueue()).run(() async {
      _require();
      return _access._call(operation);
    });
  }

  void _require() {
    _access._check();
    _requireActiveAccess(_access);
  }

  static void _checkId(String id) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'messageId');
    }
  }

  static void _validateMessage(NyxPluginMessage message) {
    _checkId(message.id);
    if (!const {'user', 'assistant', 'system'}.contains(message.role) ||
        message.text.length > 65536 ||
        message.swipeIndex < 0 ||
        message.swipeIndex > 63 ||
        (message.swipes.isEmpty && message.swipeIndex != 0) ||
        (message.swipes.isNotEmpty &&
            message.swipeIndex >= message.swipes.length) ||
        message.swipes.length > 64 ||
        message.swipes.any((s) => s.length > 65536)) {
      throw ArgumentError('message 参数无效');
    }
  }
}

final class NyxPluginPrompt {
  NyxPluginPrompt._(
    this._access,
    this._ports,
    this._ledger,
    this.read,
    this.set,
  );
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final PluginPromptInjectionLedger? _ledger;
  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String? text) set;
  // 仅兼容未提供共享账本的旧宿主；原生会话不维护第二份注入状态。
  final Map<String, NyxPromptInjection> _fallbackInjections = {};
  final _queue = _SdkMutationQueue();

  /// 宿主共享账本在生成成功后消费一次性片段；旧宿主需由插件自行撤回。
  bool get hostConsumesEphemeral => _ledger != null;
  Future<void> inject(NyxPromptInjection injection) => _queue.run(() async {
    _require('prompt.write', write: true);
    if (_ledger == null) {
      if (!_fallbackInjections.containsKey(injection.key) &&
          _fallbackInjections.length >= 128) {
        throw StateError('提示词注入数量超限');
      }
      final size = _fallbackInjections.values
          .where((item) => item.key != injection.key)
          .fold<int>(
            injection.content.length,
            (size, item) => size + item.content.length,
          );
      if (size > 262144) throw ArgumentError('提示词注入长度超限');
    }
    await _access._call(() async {
      final ports = _ports;
      if (_ledger != null) {
        _ledger.inject(_access, injection);
      } else if (ports is NyxPluginPromptPorts) {
        await (ports as NyxPluginPromptPorts).injectPrompt(_access, injection);
      }
      _access._check();
      if (_ledger == null) _fallbackInjections[injection.key] = injection;
    });
  });

  Future<bool> uninject(String key) => _queue.run(() async {
    _require('prompt.write', write: true);
    NyxPluginChat._checkId(key);
    if (!_snapshot.any((item) => item.key == key)) return false;
    return _access._call(() async {
      final ports = _ports;
      if (_ledger != null) {
        _ledger.uninject(_access, key);
      } else if (ports is NyxPluginPromptPorts) {
        await (ports as NyxPluginPromptPorts).uninjectPrompt(_access, key);
      }
      _access._check();
      if (_ledger == null) return _fallbackInjections.remove(key) != null;
      return true;
    });
  });

  Future<List<NyxPromptInjection>> listInjections() => _queue.run(() async {
    _require('prompt.read');
    return _snapshot;
  });

  List<NyxPromptInjection> get _snapshot =>
      _ledger?.listInjections(_access) ??
      List.unmodifiable(
        _fallbackInjections.values.toList()..sort((a, b) {
          final order = a.order.compareTo(b.order);
          return order == 0 ? a.key.compareTo(b.key) : order;
        }),
      );

  void _require(String permission, {bool write = false}) {
    _access._check();
    if (write) _requireActiveAccess(_access);
  }

  void _revoke() {
    if (_ledger != null) {
      _ledger.revoke(_access);
      return;
    }
    final keys = _fallbackInjections.keys.toList(growable: false);
    _fallbackInjections.clear();
    final ports = _ports;
    if (ports is! NyxPluginPromptPorts) return;
    // 旧宿主自行保存注入；撤销租约时逐键清理，清理失败不阻断撤销。
    for (final key in keys) {
      try {
        unawaited(
          (ports as NyxPluginPromptPorts)
              .uninjectPrompt(_access, key)
              .catchError((Object _) {}),
        );
      } on Object {
        // 清理失败不影响撤销流程。
      }
    }
  }
}

final class NyxPluginTables {
  const NyxPluginTables._(
    this.read,
    this.replace,
    this.snapshot,
    this.openManager,
    this.review,
  );

  final Future<List<Map<String, Object?>>> Function(String table) read;
  final Future<void> Function(String table, List<Map<String, Object?>> rows)
  replace;

  final Future<TableDocument?> Function(String table) snapshot;

  /// 打开当前会话表格管理页，以便创建或选择明确的目标表。
  final Future<void> Function() openManager;

  /// 返回 null 表示未批准；只返回经过用户批准并成功持久化的表格。
  final Future<TableDocument?> Function(TableExtractionDraft draft) review;
}

final class NyxPluginGeneration {
  NyxPluginGeneration._(this._host, this._access, this._ports, this.request);

  final NyxPluginHostContext _host;
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Future<String?> Function(String prompt) request;
  NyxPluginRawGenerationPorts get _raw => _ports is NyxPluginRawGenerationPorts
      ? _ports as NyxPluginRawGenerationPorts
      : throw UnsupportedError('宿主尚未提供 raw generation 能力');
  Future<NyxGenerationResult?> requestRawDetailed(
    NyxRawGenerationRequest request,
  ) async {
    _require();
    final ports = _ports;
    if (ports is! NyxPluginDetailedGenerationPorts) {
      throw UnsupportedError('宿主尚未提供 detailed generation 能力');
    }
    final operation = _RawGenerationOperation(_access, request, stream: false);
    try {
      operation.check();
      final result = await operation.race(
        (ports as NyxPluginDetailedGenerationPorts).requestRawDetailed(
          _access,
          operation.request,
        ),
      );
      operation.check();
      return result;
    } finally {
      operation.dispose();
    }
  }

  static void _requireTextResult(NyxRawGenerationRequest request) {
    if (request.options.tools.isNotEmpty) {
      throw ArgumentError('tools 需要 requestRawDetailed，以保留工具调用结果');
    }
  }

  Future<String?> requestRaw(NyxRawGenerationRequest request) async {
    _require();
    _requireTextResult(request);
    final operation = _RawGenerationOperation(_access, request, stream: false);
    try {
      operation.check();
      final result = await operation.race(
        _raw.requestRaw(_access, operation.request),
      );
      operation.check();
      return result;
    } finally {
      operation.dispose();
    }
  }

  Stream<String> streamRaw(NyxRawGenerationRequest request) {
    _requireTextResult(request);
    late final StreamController<String> controller;
    StreamSubscription<String>? subscription;
    _RawGenerationOperation? operation;
    var stopped = false;

    void stop([Object? error, StackTrace? stack]) {
      if (stopped) return;
      stopped = true;
      operation?.dispose();
      final source = subscription;
      if (source != null) unawaited(source.cancel());
      if (error != null) controller.addError(error, stack);
      unawaited(controller.close());
    }

    controller = StreamController<String>(
      onListen: () {
        try {
          _require();
          final current = _RawGenerationOperation(
            _access,
            request,
            stream: true,
          );
          operation = current;
          current.onStop = stop;
          current.check();
          subscription = _raw
              .streamRaw(_access, current.request)
              .listen(
                (chunk) {
                  if (stopped) return;
                  try {
                    current.check();
                    controller.add(chunk);
                  } catch (error, stack) {
                    stop(error, stack);
                  }
                },
                onError: (Object error, StackTrace stack) => stop(error, stack),
                onDone: stop,
              );
          if (stopped) {
            unawaited(subscription!.cancel());
          } else if (controller.isPaused) {
            subscription!.pause();
          }
        } catch (error, stack) {
          stop(error, stack);
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        stopped = true;
        operation?.dispose(cancel: true);
        return subscription?.cancel();
      },
    );
    return controller.stream;
  }

  void _require() {
    _access._check();
    _requireActiveAccess(_access);
  }
}

/// 把调用方取消和租约撤销链接到宿主令牌，完成后移除监听，避免长会话积累。
final class _RawGenerationOperation {
  _RawGenerationOperation(
    this.access,
    NyxRawGenerationRequest source, {
    required bool stream,
  }) : sourceToken = source.cancellationToken {
    request = NyxRawGenerationRequest(
      systemPrompt: source.systemPrompt,
      messages: source.messages,
      stream: stream,
      cancellationToken: token,
      conversationIdentity: source.conversationIdentity,
      onTextDelta: source.onTextDelta,
      onReasoningDelta: source.onReasoningDelta,
      maxTokens: source.maxTokens,
      jsonSchema: source.options.jsonSchema,
      tools: source.options.tools,
      toolChoice: source.options.toolChoice,
    );
    access._revokeListeners.add(_revoke);
    sourceToken?._listeners.add(_cancel);
    if (!access.isCurrent) {
      _revoke();
    } else if (sourceToken?.isCancelled == true) {
      _cancel();
    }
  }

  final NyxPluginAccess access;
  final NyxPluginCancellationToken? sourceToken;
  final token = NyxPluginCancellationToken();
  late final NyxRawGenerationRequest request;
  final _stopped = Completer<Object>();
  Object? _error;
  void Function(Object error)? onStop;

  void _revoke() => _stop(const PluginStateException(PluginStateIssue.stale));
  void _cancel() => _stop(StateError('生成已取消'));

  void _stop(Object error) {
    if (_error != null) return;
    _error = error;
    token.cancel();
    _stopped.complete(error);
    onStop?.call(error);
  }

  void check() {
    access._check();
    if (sourceToken?.isCancelled == true) _cancel();
    final error = _error;
    if (error != null) throw error;
  }

  Future<T> race<T>(Future<T> pending) {
    final result = Completer<T>();
    unawaited(
      pending.then(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    unawaited(
      _stopped.future.then((error) {
        if (!result.isCompleted) result.completeError(error);
      }),
    );
    return result.future;
  }

  void dispose({bool cancel = false}) {
    access._revokeListeners.remove(_revoke);
    sourceToken?._listeners.remove(_cancel);
    onStop = null;
    if (cancel) token.cancel();
  }
}

final class NyxPluginResources {
  const NyxPluginResources._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  NyxPluginResourcePorts get _resourcePorts => _ports is NyxPluginResourcePorts
      ? _ports as NyxPluginResourcePorts
      : throw UnsupportedError('宿主尚未提供会话资源能力');
  Future<NyxPluginResourceSnapshot> read() {
    _require('resources.read');
    return _access._call(() async {
      final snapshot = await _resourcePorts.readResources(_access);
      return NyxPluginResourceSnapshot(
        worldbookEntries: snapshot.worldbookEntries,
        regexState: snapshot.regexState,
      );
    });
  }

  Future<void> requestOverrides(Map<String, Object?> overrides) {
    _require('resources.write');
    _requireActiveAccess(_access);
    final copy = _copyMap(overrides);
    if (copy.length > 256) throw ArgumentError('资源覆盖过多');
    return (_resourceQueues[_ports] ??= _SdkMutationQueue()).run(
      () => _access._call(
        () => _resourcePorts.requestResourceOverrides(_access, copy),
      ),
    );
  }

  NyxPluginResourceDocumentPorts get _documents =>
      _ports is NyxPluginResourceDocumentPorts
      ? _ports as NyxPluginResourceDocumentPorts
      : throw UnsupportedError('宿主尚未提供资源文档能力');

  /// 即使目录为空也能取得 CAS 所需目录修订，scope 默认为当前会话。
  Future<Map<String, Object?>> catalog({
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () async =>
        _resourceMap(await _documents.readResourceCatalog(_access, scope)),
  );

  Future<List<Map<String, Object?>>> list(
    NyxResourceKind kind, {
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () async => [
      for (final item in await _documents.listResourceDocuments(
        _access,
        kind,
        scope,
      ))
        _resourceMap(item),
    ],
  );

  Future<NyxPluginResourceDocument?> get(
    NyxResourceKind kind,
    String id, {
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () => _documents.readResourceDocument(_access, kind, id, scope),
  );

  Future<NyxPluginResourceDocument?> currentPreset() =>
      _readDocument(() => _documents.readCurrentPreset(_access));
  Future<Map<String, Object?>?> currentPersona() =>
      _readDocument(() => _documents.readCurrentPersona(_access));
  Future<Map<String, Object?>?> currentModel() =>
      _readDocument(() => _documents.readCurrentModel(_access));
  Future<T> _readDocument<T>(Future<T> Function() read) {
    _require('resources.read');
    return _access._call(read);
  }

  Future<Map<String, Object?>> currentCharacter() {
    _require('character.read');
    return _access._call(() async {
      final port = _ports;
      if (port is! NyxPluginCharacterReadPorts) {
        throw UnsupportedError('宿主尚未提供当前角色只读能力');
      }
      return _resourceMap(
        await (port as NyxPluginCharacterReadPorts).readCurrentCharacter(
          _access,
        ),
      );
    });
  }

  /// 默认随会话持久化正文隔离；显式 global 才能修改共享工坊目录。
  Future<NyxPluginResourceDocument> create(
    NyxResourceKind kind,
    Map<String, Object?> content, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedCatalogRevision,
  }) {
    final copy = _resourceMap(content);
    return _writeDocument(
      scope,
      () => _documents.createResourceDocument(
        _access,
        kind,
        copy,
        scope,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }

  Future<NyxPluginResourceDocument> update(
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) {
    final copy = _resourceMap(content);
    return _writeDocument(
      scope,
      () => _documents.updateResourceDocument(
        _access,
        kind,
        id,
        copy,
        scope,
        expectedRevision: expectedRevision,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }

  Future<void> delete(
    NyxResourceKind kind,
    String id, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) => _writeDocument(
    scope,
    () => _documents.deleteResourceDocument(
      _access,
      kind,
      id,
      scope,
      expectedRevision: expectedRevision,
      expectedCatalogRevision: expectedCatalogRevision,
    ),
  );

  Future<T> _writeDocument<T>(
    NyxResourceScope scope,
    Future<T> Function() write,
  ) {
    _requireActiveAccess(_access);
    _access._check();
    return (_resourceQueues[_ports] ??= _SdkMutationQueue()).run(() {
      _requireActiveAccess(_access);
      return _access._call(write);
    });
  }

  void _require(String permission) {
    _access._check();
  }
}

final class NyxPluginCommands {
  NyxPluginCommands._(this._access, this._entry, this._isStarting);
  final NyxPluginAccess _access;
  final _RuntimePlugin _entry;
  final bool Function() _isStarting;
  Map<String, NyxPluginCommand> get registered {
    _require(allowStarting: true);
    return Map.unmodifiable({
      for (final command in _entry.commands.values)
        command.name: NyxPluginCommand(
          name: command.name,
          description: command.description,
          parameters: command.parameters,
          action: (arguments) async {
            _require();
            if (!identical(_entry.commands[command.name], command)) {
              throw StateError('命令已撤销或被替换');
            }
            await run(command.name, arguments);
          },
        ),
    });
  }

  void register(NyxPluginCommand command) {
    _require(allowStarting: true);
    if (_entry.commands.containsKey(command.name)) {
      throw ArgumentError.value(command.name, 'name', '命令已注册');
    }
    _entry.commands[command.name] = command;
  }

  bool unregister(String name) {
    _require(allowStarting: true);
    return _entry.commands.remove(name) != null;
  }

  Future<void> run(String name, Map<String, Object?> arguments) async {
    _require();
    final command =
        _entry.commands[name] ??
        (throw ArgumentError.value(name, 'name', '未知命令'));
    if (arguments.length != command.parameters.length ||
        arguments.keys.any((key) => !command.parameters.containsKey(key))) {
      throw ArgumentError('命令参数无效');
    }
    if (!_entry.runningCommands.add(name)) throw StateError('命令正在执行');
    try {
      await _access._call(() async {
        await command.action(_copyMap(arguments));
      });
    } finally {
      _entry.runningCommands.remove(name);
    }
  }

  void _require({bool allowStarting = false}) {
    _access._check();
    if (!_access._active && !(allowStarting && _isStarting())) {
      throw StateError('插件尚未激活');
    }
  }
}

Map<String, Object?> _copyMap(Map<String, Object?> value) =>
    Map<String, Object?>.from(VariableValues(value).entries);

Map<String, Object?> _mutableMap(Map<String, Object?> value) =>
    (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();

NyxPluginMessage _copyMessage(NyxPluginMessage message) => NyxPluginMessage(
  id: message.id,
  role: message.role,
  text: message.text,
  swipeIndex: message.swipeIndex,
  hidden: message.hidden,
  swipes: List.unmodifiable(message.swipes),
  toolCalls: List.unmodifiable(message.toolCalls.map(_copyMap)),
  toolCallId: message.toolCallId,
  toolName: message.toolName,
  providerParts: List.unmodifiable(message.providerParts.map(_copyMap)),
);

void _requireActiveAccess(NyxPluginAccess access) {
  if (!access._active) throw StateError('插件尚未激活');
}

final class NyxPluginFiles {
  const NyxPluginFiles._(this._read);

  final Future<List<int>> Function(String path) _read;

  /// 只读当前包资产，拒绝绝对路径、跳级、路径编码和平台路径分隔符。
  Future<List<int>> readAsset(String relativePath) {
    if (relativePath.length > 512 ||
        relativePath
            .split('/')
            .any(
              (part) =>
                  part == '.' ||
                  part == '..' ||
                  !RegExp(r'^[A-Za-z0-9_. -]+$').hasMatch(part) ||
                  part.endsWith('.') ||
                  part.endsWith(' '),
            )) {
      throw const PluginPackageException('files', '插件资源路径无效');
    }
    return _read(relativePath);
  }
}

final class NyxPluginNetwork {
  const NyxPluginNetwork._(this.request);

  final Future<NyxPluginNetworkResponse> Function(
    NyxPluginNetworkRequest request,
  )
  request;
}

final class NyxPluginStorage {
  const NyxPluginStorage._(this._host, this._repository);

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  static const _prefix = 'nyx.kv.';

  Future<String?> get(String key) => _host._call(
    'storage.local',
    () => _repository.get(_host._access.scope, _storageKey(key)),
  );

  Future<Map<String, String>> read() => _host._call(
    'storage.local',
    () async => Map.unmodifiable({
      for (final entry in (await _repository.read(_host._access.scope)).entries)
        if (entry.key.startsWith(_prefix))
          entry.key.substring(_prefix.length): entry.value,
    }),
  );

  Future<void> set(String key, String value) => _host._write(
    'storage.local',
    () => _repository.set(
      _host._access.scope,
      _storageKey(key),
      value,
      isCurrent: () => _host._access.isCurrent,
    ),
  );

  static String _storageKey(String key) {
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,121}$').hasMatch(key)) {
      throw ArgumentError.value(key, 'key');
    }
    return '$_prefix$key';
  }
}

/// 声明式设置仅能访问该清单中的键；未保存时使用字段默认值。
final class NyxPluginSettings {
  NyxPluginSettings._(this._host, this._repository) {
    unawaited(_host.revoked.then((_) => _changes.close()));
  }

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;
  List<PluginSettingField> get fields =>
      _host.release.manifest.contributions.settingsSchema;

  Future<Map<String, Object?>> read() => _host._access._call(() async {
    final stored = await _repository.read(_host._access.scope);
    return Map.unmodifiable({
      for (final field in fields)
        field.key: _decode(field, stored[_settingKey(field.key)]),
    });
  });

  Future<T?> get<T>(String key) => _host._access._call<T?>(() async {
    final field = _field(key);
    final raw = await _repository.get(_host._access.scope, _settingKey(key));
    final value = _decode(field, raw);
    if (value == null) return null;
    if (value is! T) throw ArgumentError('设置 $key 的读取类型不匹配');
    return value as T;
  });

  /// null 清除该值的覆盖，后续读取回到字段默认值。
  Future<void> set<T>(String key, T? value) => _host._access._call(() async {
    _host._requireActive();
    if (!_field(key).isValidValue(value)) {
      throw ArgumentError.value(value, key, '设置值与声明不符');
    }
    await _repository.set(
      _host._access.scope,
      _settingKey(key),
      jsonEncode(value),
      isCurrent: () => _host._access.isCurrent,
    );
    if (_host._access.isCurrent && !_changes.isClosed) _changes.add(key);
  });

  PluginSettingField _field(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    throw ArgumentError.value(key, 'key', '未声明的插件设置');
  }

  // 将清单允许的任意键映射到旧仓库的有界 ASCII 键空间。
  static String _settingKey(String key) =>
      'nyx.settings.${_settingsKeyEncoder(key)}';

  static Object? _decode(PluginSettingField field, String? raw) {
    final Object? value;
    try {
      value = (raw == null ? null : jsonDecode(raw)) ?? field.defaultValue;
    } on FormatException {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    if (!field.isValidValue(value)) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    return field.type == PluginSettingFieldType.slider && value is num
        ? value.toDouble()
        : value;
  }
}

String _settingsKeyEncoder(String input) =>
    sha256.convert(utf8.encode(input)).toString();

enum NyxPluginOverlayKind {
  dialog,
  bottomSheet,
  floatingButton;

  static NyxPluginOverlayKind of(PluginSlotContribution contribution) =>
      switch (contribution.metadata['presentation']) {
        'bottomSheet' => bottomSheet,
        'floatingButton' => floatingButton,
        _ => dialog,
      };
}

final class NyxPluginOverlay {
  const NyxPluginOverlay._(this.contribution, this.kind);

  final PluginSlotContribution contribution;
  final NyxPluginOverlayKind kind;
}

final class NyxPluginUi {
  const NyxPluginUi._(this._host, this._runtime, this._entry);

  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  /// 同一 ID 再注册会更新贡献；旧按钮和旧浮层失效。
  void register(PluginSlotContribution contribution) {
    _host._require('ui.render');
    if (contribution.pluginId != _host.pluginId ||
        contribution.contributionId.trim().isEmpty ||
        !_host.release.manifest.contributions.slots.contains(
          contribution.slot,
        )) {
      throw const PluginPackageException('slot', '插件贡献不属于其声明的槽位');
    }
    _entry.slots[contribution.contributionId] = contribution;
    _runtime._slotsChanged(_entry);
  }

  void unregister(String contributionId) {
    _host._require('ui.render');
    if (_entry.slots.remove(contributionId) != null) {
      _runtime._slotsChanged(_entry);
    }
  }

  bool showOverlay(String contributionId) {
    _host._require('ui.render');
    final item = _entry.slots[contributionId];
    return item != null && _runtime.showOverlay(item);
  }

  bool dismissOverlay([String? contributionId]) {
    _host._require('ui.render');
    final open = _runtime.overlay;
    if (open == null ||
        !_runtime._isActive(_entry) ||
        open.contribution.pluginId != _host.pluginId ||
        (contributionId != null &&
            open.contribution.contributionId != contributionId)) {
      return false;
    }
    _runtime.dismissOverlay(open);
    return true;
  }
}

/// 扩展点注册入口。一方与三方插件共用，注册随租约撤销自动清除。
final class NyxPluginExtensionPoints {
  const NyxPluginExtensionPoints._(this._host, this._runtime, this._entry);

  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  void _put<T>(Map<String, T> target, String id, T value) {
    _host._access._check();
    target[id] = value;
    _runtime._slotsChanged(_entry);
  }

  void registerPromptProcessor(NyxPromptProcessor value) =>
      _put(_entry.promptProcessors, value.id, value);

  /// 首次启动只暂存，整个依赖组成功激活后才对回复读取器可见。
  void registerReplyVariableProjection(NyxReplyVariableProjection value) =>
      _put(_entry.variableProjections, value.id, value);

  /// 格式解释由插件提供；SDK 负责注册所有权与同步撤销。
  void registerRuleImportInterpreter(RuleImportBlockInterpreter value) =>
      _put(_entry.ruleInterpreters, value.id, value);

  void registerStatusHudSource(NativeStatusHudSource value) =>
      _put(_entry.hudSources, value.id, value);

  void registerReplyProcessor(NyxReplyProcessor value) =>
      _put(_entry.replyProcessors, value.id, value);

  void registerMessageRenderer(NyxMessageRenderer value) =>
      _put(_entry.messageRenderers, value.id, value);

  void registerSessionLayer(NyxSessionLayer value) =>
      _put(_entry.sessionLayers, value.id, value);

  /// 请求宿主主动展示本插件已登记的会话层 [layerId]；是否展示由宿主决定。
  /// 宿主展示后完成为 true；宿主拒绝、被新请求替换或租约撤销时完成为 false。
  Future<bool> requestPresent(String layerId) {
    _host._require('ui.render');
    if (!_entry.sessionLayers.containsKey(layerId)) {
      throw ArgumentError.value(layerId, 'layerId', '会话层未登记');
    }
    final request = NyxSessionLayerPresentRequest._(_entry, layerId);
    _runtime._requestPresent(request);
    unawaited(
      _host.revoked.then((_) => _runtime.completePresent(request, false)),
    );
    return request._done.future;
  }

  void registerExporter(NyxExporter value) =>
      _put(_entry.exporters, value.id, value);

  void registerCardRuntime(NyxCardRuntime value) {
    _host._access._check();
    final id = value.pluginId;
    _entry.cardRuntimes[id] = value;
    _entry.cardRuntimeRegistrations[id] = Object();
    _runtime._slotsChanged(_entry);
  }

  /// 只移除本插件登记的扩展，不影响其他插件；同类同 ID 可再次注册。
  bool unregister(String kind, String id) {
    _host._access._check();
    final bool removed;
    switch (kind) {
      case 'promptProcessor':
        removed = _entry.promptProcessors.remove(id) != null;
      case 'replyVariableProjection':
        removed = _entry.variableProjections.remove(id) != null;
      case 'ruleImportInterpreter':
        removed = _entry.ruleInterpreters.remove(id) != null;
      case 'statusHudSource':
        removed = _entry.hudSources.remove(id) != null;
      case 'replyProcessor':
        removed = _entry.replyProcessors.remove(id) != null;
      case 'messageRenderer':
        removed = _entry.messageRenderers.remove(id) != null;
      case 'sessionLayer':
        removed = _entry.sessionLayers.remove(id) != null;
        final pending = _runtime._presentRequest;
        if (pending != null &&
            identical(pending._entry, _entry) &&
            pending.layerId == id) {
          _runtime.completePresent(pending, false);
        }
      case 'exporter':
        removed = _entry.exporters.remove(id) != null;
      case 'cardRuntime':
        removed = _entry.cardRuntimes.remove(id) != null;
        _entry.cardRuntimeRegistrations.remove(id);
      case 'importer':
        removed = _entry.importers.remove(id);
        if (removed) {
          NyxImporterRegistry.instance.unregister(_host.pluginId, id);
        }
      default:
        throw ArgumentError.value(kind, 'kind', '未知扩展类型');
    }
    if (removed) _runtime._slotsChanged(_entry);
    return removed;
  }

  /// 导入发生在会话外，登记到全局导入器目录，租约撤销时移除。
  void registerImporter(NyxImporter value) {
    _host._access._check();
    _entry.importers.add(value.id);
    NyxImporterRegistry.instance.register(_host.pluginId, value);
  }
}

/// 插件发起的会话层展示请求，宿主处理后以 [NyxPluginRuntimeRegistry.completePresent] 回复。
final class NyxSessionLayerPresentRequest {
  NyxSessionLayerPresentRequest._(this._entry, this.layerId);

  final _RuntimePlugin _entry;
  final String layerId;
  final _done = Completer<bool>();

  String get pluginId => _entry.release.manifest.id;
}

final class _RuntimePlugin {
  _RuntimePlugin(this.release, this.access);

  final NyxPluginRelease release;
  final NyxPluginAccess access;
  final slots = <String, PluginSlotContribution>{};
  final commands = <String, NyxPluginCommand>{};
  final peerServices = <String, _PeerServiceRegistration>{};
  final runningCommands = <String>{};
  late final NyxPluginHostContext host;
  final promptProcessors = <String, NyxPromptProcessor>{};
  final variableProjections = <String, NyxReplyVariableProjection>{};
  final ruleInterpreters = <String, RuleImportBlockInterpreter>{};
  final hudSources = <String, NativeStatusHudSource>{};
  late final _domainExtensions = PluginDomainExtensionBindings(
    sessionId: access.sessionId,
    isCurrent: () => access.isCurrent && access._active,
  );

  void publishDomainExtensions() => _domainExtensions.synchronize(
    projections: variableProjections,
    interpreters: ruleInterpreters,
    hudSources: hudSources,
  );
  final replyProcessors = <String, NyxReplyProcessor>{};
  final messageRenderers = <String, NyxMessageRenderer>{};
  final sessionLayers = <String, NyxSessionLayer>{};
  final exporters = <String, NyxExporter>{};
  final cardRuntimes = <String, NyxCardRuntime>{};
  final cardRuntimeRegistrations = <String, Object>{};
  final importers = <String>{};

  void revoke() {
    _domainExtensions.dispose();
    variableProjections.clear();
    ruleInterpreters.clear();
    hudSources.clear();
    host.prompt._revoke();
    access._revoke();
    host.events._revoke();
    for (final service in peerServices.values) {
      service.revoke();
    }
    peerServices.clear();
    slots.clear();
    commands.clear();
    promptProcessors.clear();
    replyProcessors.clear();
    messageRenderers.clear();
    sessionLayers.clear();
    exporters.clear();
    cardRuntimes.clear();
    cardRuntimeRegistrations.clear();
    if (importers.isNotEmpty) {
      NyxImporterRegistry.instance.unregisterPlugin(release.manifest.id);
      importers.clear();
    }
  }
}

/// 一个注册表只承载一个会话。启动失败时保留既有运行实例和槽位。
final class NyxPluginRuntimeRegistry {
  NyxPluginRuntimeRegistry({
    required this.sessionId,
    required this._eventBus,
    required this._stateRepository,
    required this._ports,
    required this._startPlugin,
  }) {
    PluginStateScope(sessionId: sessionId, pluginId: 'nyx', digest: '0' * 64);
  }

  final String sessionId;
  final NyxEventBus _eventBus;
  final PluginSessionStateRepository _stateRepository;
  final NyxPluginHostPorts _ports;
  final NyxPluginEntrypoint _startPlugin;
  final _changes = StreamController<int>.broadcast();
  final _starting = <_RuntimePlugin>{};
  Map<String, _RuntimePlugin> _active = {};
  bool _changing = false;
  int _coordinationGeneration = 0;
  bool _disposed = false;
  int _revision = 0;
  NyxPluginOverlay? _overlay;
  final _runningActions = <PluginSlotContribution>{};
  final _peerCalls = <String, NyxPluginCallContext>{};
  int _peerServiceSequence = 0;
  int _peerRequestSequence = 0;

  Stream<int> get changes => _changes.stream;
  int get revision => _revision;
  Set<String> get activePluginIds => Set.unmodifiable(_active.keys);
  NyxPluginOverlay? get overlay => _overlay;

  NyxSessionLayerPresentRequest? _presentRequest;

  /// 待宿主处理的展示请求；插件未激活或会话层已不在时为 null。
  NyxSessionLayerPresentRequest? get presentRequest {
    final request = _presentRequest;
    if (request == null ||
        !_isActive(request._entry) ||
        !request._entry.sessionLayers.containsKey(request.layerId)) {
      return null;
    }
    return request;
  }

  void _requestPresent(NyxSessionLayerPresentRequest request) {
    final previous = _presentRequest;
    _presentRequest = request;
    if (previous != null) completePresent(previous, false);
    if (_isActive(request._entry)) _notify();
  }

  /// 宿主展示或拒绝后调用；重复调用无效。
  void completePresent(NyxSessionLayerPresentRequest request, bool presented) {
    if (identical(_presentRequest, request)) _presentRequest = null;
    if (!request._done.isCompleted) request._done.complete(presented);
  }

  /// 可信请求装配器按插件命名空间读取；租约撤销会立即移除对应快照。
  Map<String, List<NyxPromptInjection>> get promptInjections =>
      Map.unmodifiable({
        for (final entry in _active.entries)
          entry.key: entry.value.host.prompt._snapshot,
      });

  /// 命令回调始终通过原租约守卫，即使调用方保留旧命令对象也不能执行。
  Map<String, Map<String, NyxPluginCommand>> get commands => Map.unmodifiable({
    for (final entry in _active.entries)
      entry.key: entry.value.host.commands.registered,
  });

  List<NyxRegisteredExtension<T>> _extensions<T>(
    Map<String, T> Function(_RuntimePlugin entry) select,
    int Function(T value) priority,
  ) => sortExtensions([
    for (final entry in _active.values)
      for (final value in select(entry).values)
        NyxRegisteredExtension(
          entry.release.manifest.id,
          value,
          priority(value),
        ),
  ]);

  List<NyxRegisteredExtension<NyxPromptProcessor>> get promptProcessors =>
      _extensions((entry) => entry.promptProcessors, (value) => value.priority);

  List<NyxRegisteredExtension<NyxReplyProcessor>> get replyProcessors =>
      _extensions((entry) => entry.replyProcessors, (value) => value.priority);

  List<NyxRegisteredExtension<NyxMessageRenderer>> get messageRenderers =>
      _extensions((entry) => entry.messageRenderers, (value) => value.priority);

  List<NyxRegisteredExtension<NyxSessionLayer>> get sessionLayers =>
      _extensions((entry) => entry.sessionLayers, (_) => 0);

  List<NyxRegisteredExtension<NyxExporter>> get exporters =>
      _extensions((entry) => entry.exporters, (_) => 0);

  List<NyxRegisteredExtension<NyxCardRuntime>> get cardRuntimes =>
      _extensions((entry) => entry.cardRuntimes, (_) => 0);

  /// 判断卡片所需插件：显式 requires 优先，否则查找声明该协议的卡运行时。
  /// 返回 null 表示核心自行处理；所需插件未启用时 runtime 为 null。
  NyxCardRuntimeResolution? cardRuntimeFor(NyxCardRuntimeRequest request) {
    final required = request.requires;
    for (final item in cardRuntimes) {
      if (required != null && required.isNotEmpty
          ? item.pluginId == required
          : item.value.protocols.contains(request.protocol)) {
        return NyxCardRuntimeResolution(
          item.pluginId,
          item.value,
          registrationToken: _active[item.pluginId]
              ?.cardRuntimeRegistrations[item.value.pluginId],
        );
      }
    }
    return required == null || required.isEmpty
        ? null
        : NyxCardRuntimeResolution(required, null);
  }

  Future<void> activate(NyxPluginRelease release) => reconcile([
    for (final entry in _active.values)
      if (entry.release.manifest.id != release.manifest.id) entry.release,
    release,
  ]);

  /// 暂停插件时一并暂停直接或间接依赖它的插件。
  Future<void> pause(String pluginId) {
    final removed = {
      pluginId,
      ...dependentPlugins(pluginId, {
        for (final entry in _active.entries)
          entry.key: entry.value.release.dependencies,
      }),
    };
    return reconcile([
      for (final entry in _active.values)
        if (!removed.contains(entry.release.manifest.id)) entry.release,
    ]);
  }

  Future<void> resume(NyxPluginRelease release) => activate(release);

  /// 文档销毁时同步撤销上下文与依赖方，异步协调未完成也不能继续读写。
  void revoke(String pluginId) {
    if (_disposed) return;
    // 同步撤销会使正在等待启动的协调失效，不能重新发布旧 next 快照。
    _coordinationGeneration++;
    final removed = {
      pluginId,
      ...dependentPlugins(pluginId, {
        for (final entry in {..._active.values, ..._starting})
          entry.release.manifest.id: entry.release.dependencies,
      }),
    };
    for (final id in removed) {
      _active.remove(id)?.revoke();
    }
    for (final entry in _starting.toList()) {
      if (removed.contains(entry.release.manifest.id)) entry.revoke();
    }
    _clearStaleOverlay();
    _notify();
  }

  /// 更新依赖时一并重建受影响的运行实例。
  Future<void> reconcile(Iterable<NyxPluginRelease> releases) async {
    if (_disposed || _changing) {
      throw StateError('插件运行时已关闭或正在变更');
    }
    _changing = true;
    final generation = _coordinationGeneration;
    void checkGeneration() {
      if (_disposed || generation != _coordinationGeneration) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    final next = <String, _RuntimePlugin>{};
    try {
      final ordered = _dependencyOrder(releases);
      checkGeneration();
      for (final release in ordered) {
        checkGeneration();
        final id = release.manifest.id;
        final existing = _active[id];
        final changedDependency = release
            .manifest
            .contributions
            .dependencies
            .keys
            .any((id) => !identical(next[id], _active[id]));
        if (existing != null &&
            identical(existing.release, release) &&
            !changedDependency) {
          next[id] = existing;
          continue;
        }
        final access = NyxPluginAccess._(
          PluginStateScope(
            sessionId: sessionId,
            pluginId: id,
            digest: release.digest,
          ),
        );
        final entry = _RuntimePlugin(release, access);
        entry.host = NyxPluginHostContext._(
          release: release,
          access: access,
          runtime: this,
          entry: entry,
        );
        _starting.add(entry);
        await _startPlugin(release, entry.host);
        access._check();
        checkGeneration();
        next[id] = entry;
      }
      checkGeneration();
      for (final entry in next.values) {
        entry.access._check();
      }
      if (next.length != _active.length ||
          next.entries.any(
            (item) => !identical(item.value, _active[item.key]),
          )) {
        final previous = _active;
        _active = next;
        for (final entry in previous.entries.toList().reversed) {
          if (!identical(next[entry.key], entry.value)) entry.value.revoke();
        }
        for (final entry in next.values) {
          entry.access._activate();
          entry.publishDomainExtensions();
        }
        _clearStaleOverlay();
        _notify();
      }
    } finally {
      for (final entry in _starting) {
        if (!_isActive(entry)) entry.revoke();
      }
      _starting.clear();
      _changing = false;
    }
  }

  static List<NyxPluginRelease> _dependencyOrder(
    Iterable<NyxPluginRelease> releases,
  ) {
    final byId = <String, NyxPluginRelease>{};
    for (final release in releases) {
      final id = release.manifest.id;
      if (byId.containsKey(id)) {
        throw ArgumentError.value(id, 'releases', '运行列表含重复插件');
      }
      byId[id] = release;
    }
    final ordered = <NyxPluginRelease>[];
    final visiting = <String>{};
    final visited = <String>{};
    void visit(String id) {
      if (visited.contains(id)) return;
      if (!visiting.add(id)) {
        throw PluginPackageException('dependency', '插件运行依赖存在循环：$id');
      }
      final release = byId[id];
      if (release == null) {
        throw PluginPackageException('dependency', '运行列表缺少插件依赖：$id');
      }
      for (final dependency
          in release.manifest.contributions.dependencies.keys) {
        visit(dependency);
      }
      visiting.remove(id);
      visited.add(id);
      ordered.add(release);
    }

    for (final id in byId.keys) {
      visit(id);
    }
    return ordered;
  }

  List<PluginSlotContribution> contributionsFor(PluginSlotId slot) {
    final result =
        [
          for (final entry in _active.values)
            for (final item in entry.slots.values)
              if (item.visible && item.slot == slot) item,
        ]..sort((a, b) {
          final priority = b.priority.compareTo(a.priority);
          if (priority != 0) return priority;
          final plugin = a.pluginId.compareTo(b.pluginId);
          return plugin == 0
              ? a.contributionId.compareTo(b.contributionId)
              : plugin;
        });
    return List.unmodifiable(result);
  }

  NyxPluginSettings? settingsFor(PluginSlotContribution item) =>
      item.slot == PluginSlotId.pluginSettings && isCurrent(item)
      ? _active[item.pluginId]!.host.settings
      : null;

  bool isCurrent(PluginSlotContribution item) =>
      item.visible &&
      item.enabled &&
      identical(_active[item.pluginId]?.slots[item.contributionId], item);

  Future<void> runAction(
    PluginSlotContribution item,
    Map<String, Object?> contextData,
  ) async {
    if (!isCurrent(item) || !_runningActions.add(item)) return;
    final entry = _active[item.pluginId]!;
    try {
      entry.access._check();
      final ports = _ports;
      final input = VariableValues(contextData).entries;
      final captured = ports is NyxPluginActionContextPorts
          ? (ports as NyxPluginActionContextPorts).captureActionContext(
              entry.access,
              input,
            )
          : input;
      final snapshot = VariableValues({...captured, 'sessionId': sessionId})
          .entries;
      await entry.access._call(() async => item.onAction?.call(snapshot));
    } finally {
      _runningActions.remove(item);
    }
  }

  bool showOverlay(PluginSlotContribution item) {
    if (!isCurrent(item) || item.slot != PluginSlotId.chatOverlay) return false;
    final kind = NyxPluginOverlayKind.of(item);
    if (kind == NyxPluginOverlayKind.floatingButton) return false;
    if (identical(_overlay?.contribution, item)) return true;
    _overlay = NyxPluginOverlay._(item, kind);
    _notify();
    return true;
  }

  void dismissOverlay(NyxPluginOverlay overlay) {
    if (!identical(_overlay, overlay)) return;
    _overlay = null;
    _notify();
  }

  bool _isActive(_RuntimePlugin entry) =>
      identical(_active[entry.release.manifest.id], entry);

  void _slotsChanged(_RuntimePlugin entry) {
    if (!_isActive(entry)) return;
    entry.publishDomainExtensions();
    _clearStaleOverlay();
    _notify();
  }

  void _clearStaleOverlay() {
    final open = _overlay;
    if (open != null && !isCurrent(open.contribution)) _overlay = null;
    final request = _presentRequest;
    if (request != null &&
        (!_isActive(request._entry) ||
            !request._entry.sessionLayers.containsKey(request.layerId))) {
      completePresent(request, false);
    }
  }

  void _notify() {
    if (!_disposed) _changes.add(++_revision);
  }

  void dispose() {
    if (_disposed) return;
    for (final entry in {..._active.values, ..._starting}) {
      entry.revoke();
    }
    _active.clear();
    _overlay = null;
    if (_presentRequest case final request?) completePresent(request, false);
    _notify();
    _disposed = true;
    unawaited(_changes.close());
  }
}
