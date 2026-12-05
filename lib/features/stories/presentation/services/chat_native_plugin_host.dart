// 管理真实聊天会话的原生插件租约、变量持久化、提示片段、槽位与表格审阅。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_prompt_injection_ledger.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/plugins/domain/services/sample_table_tracker_plugin.dart';
import 'package:nyx/features/tables/domain/models/table_approval.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/services/session_variable_writer.dart';
import '../../domain/models/variable_values.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';

/// 应用所有者按当前会话提供已校验、已授权的原生 release 和可信 Dart 入口。
/// 不从包内脚本创建原生入口，也不将 v1 WebView 授权自动升级为 v2 权限。
final class ChatNativePluginRegistration {
  const ChatNativePluginRegistration({
    required this.release,
    required this.start,
  });

  final NyxPluginRelease release;
  final NyxPluginEntrypoint start;
}

final class ChatNativePluginScriptBinding {
  const ChatNativePluginScriptBinding({
    required this.release,
    required this.isDocumentCurrent,
    required this.readAsset,
    required this.owner,
  });

  final NyxPluginRelease release;
  final bool Function() isDocumentCurrent;
  final Future<List<int>> Function(String path) readAsset;
  final Object owner;
}

/// 默认仅自动注册表格跟踪；includeBuiltinCatalog 为当前会话接入全部内置插件。
/// includeTableTracker 仍控制是否自动注册表格，显式 plugins 不受此开关影响。
final class ChatNativePluginHost
    implements
        NyxPluginHostPorts,
        NyxPluginActionContextPorts,
        NyxPluginTableReviewPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginChatVariableMutationPort,
        NyxPluginScopedVariableMutationPort,
        NyxPluginVariableTransactionPorts,
        NyxPluginExtendedChatPorts,
        NyxPluginPromptPorts,
        NyxPluginPromptLedgerPorts,
        NyxPluginRawGenerationPorts,
        NyxPluginDetailedGenerationPorts,
        NyxPluginResourcePorts {
  ChatNativePluginHost({
    required this.model,
    required this.sessionId,
    required PluginSessionStateRepository states,
    required this._tables,
    required this._context,
    required this._isCurrent,
    this.packages,
    this.characters,
    List<ChatNativePluginRegistration> plugins = const [],
    bool includeTableTracker = true,
    bool includeBuiltinCatalog = false,
  }) : plugins = List.unmodifiable(plugins),
       _session = model.currentSession {
    if (_session == null || model.sessionId != sessionId) {
      throw StateError('原生插件需要真实的当前会话');
    }
    final registrations = [
      if (includeBuiltinCatalog)
        ...builtinRegistrations().where(
          (item) =>
              includeTableTracker ||
              item.release.manifest.id != SampleTableTrackerPlugin.id,
        )
      else if (includeTableTracker)
        ChatNativePluginRegistration(
          release: tableTrackerRelease,
          start: SampleTableTrackerPlugin.start,
        ),
      ...plugins,
    ];
    for (final registration in registrations) {
      final id = registration.release.manifest.id;
      if (_registrations.containsKey(id) ||
          (id == SampleTableTrackerPlugin.id &&
              !identical(registration.release, tableTrackerRelease))) {
        throw ArgumentError('原生插件 ID 重复或占用内置插件标识：$id');
      }
      _registrations[id] = registration;
    }
    registry = NyxPluginRuntimeRegistry(
      sessionId: sessionId,
      eventBus: eventBus,
      stateRepository: states,
      ports: this,
      startPlugin: (release, host) {
        final registration = _registrationFor(release.manifest.id);
        if (registration == null) throw StateError('插件入口已撤销');
        return registration.start(release, host);
      },
    );
    _accepted = model.acceptedTurnSerial;
    _completed = model.completedReplySerial;
    _snapshotSelectedSwipes();
    model.addListener(_onChatChanged);
  }

  static final tableTrackerRelease = NyxPluginRelease(
    manifest: SampleTableTrackerPlugin.manifest(),
    digest: sha256
        .convert(utf8.encode('nyx:sample-table-tracker:1.0.0'))
        .toString(),
  );

  /// 一键接入可信目录；显式传给 plugins 时设置 includeTableTracker: false，
  /// 并保留 includeBuiltinCatalog: false，以避免重复 ID。
  /// 保留表格插件原有 release 身份，目录入口仍校验完整发布标识。
  /// [enabledIds] 为 null 时登记全部内置插件（插件中心将这些条目作为常驻
  /// 内置能力展示）；传入集合时只登记其中已启用的插件，停用项不进入宿主。
  static List<ChatNativePluginRegistration> builtinRegistrations({
    BuiltinNativePluginCatalog? catalog,
    Set<String>? enabledIds,
  }) {
    final builtins = catalog ?? BuiltinNativePluginCatalog();
    return List.unmodifiable([
      for (final entry in builtins.entries)
        if (enabledIds == null || enabledIds.contains(entry.id))
          ChatNativePluginRegistration(
            release: entry.id == SampleTableTrackerPlugin.id
                ? tableTrackerRelease
                : entry.release,
            start: builtins.startPlugin,
          ),
    ]);
  }

  static const maxDraftLength = 100000;

  final ChatViewModel model;
  final String sessionId;
  final PluginPackageRepository? packages;

  /// 提供原生卡 `card.native`；未传时取应用依赖中的角色仓库，
  /// 两者都没有或不支持读取蓝图时插件回落到会话变量配置。
  final CharacterRepository? characters;
  Object? _cardPluginConfigs;
  final List<ChatNativePluginRegistration> plugins;
  final TableRepository Function() _tables;
  final BuildContext Function() _context;
  final bool Function() _isCurrent;
  final Object? _session;
  final eventBus = NyxEventBus();
  late final NyxPluginRuntimeRegistry registry;
  final _registrations = <String, ChatNativePluginRegistration>{};
  final _scriptRegistrations = <String, ChatNativePluginRegistration>{};
  final _scriptCurrents = <String, bool Function()>{};
  final _scriptOwners = <String, Object>{};
  final _scriptAssets = <String, Future<List<int>> Function(String)>{};
  final _scriptContexts = <String, NyxPluginHostContext>{};
  Future<void> _registrationTail = Future<void>.value();
  final _closeRoutes = <void Function()>{};
  final _sessionVariableWriter = const SessionVariableWriter();
  @override
  late final PluginPromptInjectionLedger promptInjectionLedger =
      PluginPromptInjectionLedger(sessionId: sessionId);
  final _promptLeases = <NyxPluginAccess>{};
  StreamSubscription<TableChangeEvent>? _tableChanges;
  TableRepository? _repository;
  Future<void>? _starting;
  bool _disposed = false;
  bool _reviewing = false;
  _ChatNativeGenerationLease? _generationLease;
  int _accepted = 0;
  int _completed = 0;
  ChatMessageStream? _observedSwipeStream;
  final _selectedSwipes = <String, ({int index, int count, String? turnId})>{};

  bool get isCurrent =>
      !_disposed &&
      _isCurrent() &&
      identical(model.currentSession, _session) &&
      model.sessionId == sessionId &&
      model.captureSettings() != null;

  /// 页面在确有会话与状态仓库时才调用；不会为展示用聊天创建存储或计时器。
  Future<void> start() => _starting ??= Future<void>.microtask(() async {
    if (!isCurrent) return;
    await _bindCardPluginConfigs();
    if (!isCurrent) return;
    await _reconcileRegistrations();
  });

  ChatNativePluginRegistration? _registrationFor(String id) =>
      _scriptRegistrations[id] ?? _registrations[id];

  Future<void> _reconcileRegistrations() {
    final operation = _registrationTail.then((_) async {
      if (!isCurrent) return;
      await registry.reconcile(
        runnableReleases([
          ..._registrations.values.map((item) => item.release),
          ..._scriptRegistrations.values.map((item) => item.release),
        ]),
      );
    });
    _registrationTail = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  /// 在文档开始运行前登记全部已启用脚本，依赖不受首个 SDK 调用顺序影响。
  void registerScript(ChatNativePluginScriptBinding binding) {
    final id = binding.release.manifest.id;
    if (!isCurrent ||
        !binding.isDocumentCurrent() ||
        _registrations.containsKey(id)) {
      throw StateError('脚本宿主不可用或插件 ID 已被占用');
    }
    if (identical(_scriptOwners[id], binding.owner) &&
        identical(_scriptRegistrations[id]?.release, binding.release)) {
      return;
    }
    detachScript(id);
    late final ChatNativePluginRegistration registration;
    registration = ChatNativePluginRegistration(
      release: binding.release,
      start: (_, context) {
        if (!binding.isDocumentCurrent() ||
            !identical(_scriptRegistrations[id], registration)) {
          throw StateError('脚本文档已撤销');
        }
        _scriptContexts[id] = context;
      },
    );
    _scriptRegistrations[id] = registration;
    _scriptCurrents[id] = binding.isDocumentCurrent;
    _scriptOwners[id] = binding.owner;
    _scriptAssets[id] = binding.readAsset;
  }

  /// 可安装脚本与原生卡共用当前聊天注册表；文档撤销时立即释放其 SDK 租约。
  Future<NyxPluginHostContext> attachScript({
    required NyxPluginRelease release,
    required bool Function() isDocumentCurrent,
    required Future<List<int>> Function(String path) readAsset,
    required Object owner,
  }) async {
    await start();
    final id = release.manifest.id;
    registerScript(
      ChatNativePluginScriptBinding(
        release: release,
        isDocumentCurrent: isDocumentCurrent,
        readAsset: readAsset,
        owner: owner,
      ),
    );
    await _reconcileRegistrations();
    final context = _scriptContexts[id];
    if (!isCurrent ||
        !isDocumentCurrent() ||
        !identical(_scriptOwners[id], owner) ||
        context == null ||
        !context.isCurrent) {
      // 不缓存失败结果，也不丢弃仍有效的依赖声明；依赖恢复后可再次协调。
      throw StateError('脚本文档已撤销或依赖未启用');
    }
    return context;
  }

  /// 同步撤销能力，不等待注册表队列或 WebView 的异步销毁回执。
  void detachScript(String id, {Object? owner}) {
    if (owner != null && !identical(_scriptOwners[id], owner)) return;
    if (_scriptRegistrations.remove(id) == null) return;
    _scriptCurrents.remove(id);
    _scriptOwners.remove(id);
    _scriptAssets.remove(id);
    _scriptContexts.remove(id);
    registry.revoke(id);
  }

  /// 插件启动前绑定当前卡片的 `card.native.plugins`，[dispose] 时解绑。
  Future<void> _bindCardPluginConfigs() async {
    final repository = characters;
    final character = model.currentSession?.character;
    if (repository is! CharacterNativeBlueprintRepository ||
        character == null ||
        character.format != CharacterCardFormat.nyxCard) {
      return;
    }
    final NyxCardNativeBlueprint? blueprint;
    try {
      blueprint = await (repository as CharacterNativeBlueprintRepository)
          .loadNativeBlueprint(character.id);
    } on Object {
      return;
    }
    if (!isCurrent || blueprint == null) return;
    _cardPluginConfigs = NativeCardPluginConfigs.instance.bind(
      sessionId,
      blueprint.nativeExtras,
    );
  }

  /// 按依赖拓扑顺序返回可挂载的插件；依赖缺失或未启用、处于循环依赖中的
  /// 插件及其依赖方整组不挂载，其余插件照常运行。
  static List<NyxPluginRelease> runnableReleases(
    Iterable<NyxPluginRelease> releases,
  ) => runnableInDependencyOrder(
    releases,
    idOf: (release) => release.manifest.id,
    dependenciesOf: (release) => release.dependencies,
  );

  void _check(NyxPluginAccess access) {
    final registration = _registrationFor(access.pluginId);
    if (!isCurrent ||
        !access.isCurrent ||
        access.sessionId != sessionId ||
        registration?.release.digest != access.digest ||
        (_scriptCurrents[access.pluginId]?.call() == false)) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  Future<PluginGenerationAuthorization> _authorizeGeneration(
    NyxPluginAccess access, {
    required ChatSessionSettingsToken token,
    required int revision,
    required Future<bool> Function() confirm,
    required bool Function() requestCurrent,
  }) => const PluginSessionPolicyEvaluator().authorizeGeneration(
    scope: access.scope,
    readPolicy: () => isCurrent ? model.pluginGenerationPolicy : null,
    isCurrent: () {
      _check(access);
      return model.isSettingsCurrent(token) &&
          model.currentSession!.revision == revision &&
          requestCurrent();
    },
    confirm: confirm,
  );

  _ChatNativeGenerationLease _openGeneration(
    NyxPluginAccess access, {
    NyxRawGenerationRequest? raw,
  }) {
    _require(access, 'chat.generate');
    if (_generationLease != null || !model.canChangeModel) {
      throw StateError('当前会话暂时无法生成');
    }
    final token = model.captureSettings()!;
    final revision = model.currentSession!.revision;
    final policy = model.pluginGenerationPolicy;
    late final _ChatNativeGenerationLease lease;
    lease = _ChatNativeGenerationLease(
      token: token,
      revision: revision,
      current: () {
        _check(access);
        return model.isSettingsCurrent(token) &&
            model.currentSession!.revision == revision &&
            (policy == null ||
                model.pluginGenerationPolicy?.sameSnapshot(policy) == true) &&
            ((lease.started && raw == null) || model.canChangeModel) &&
            !(raw?.cancellationToken?.isCancelled ?? false);
      },
      release: () {
        model.removeListener(lease.check);
        if (identical(_generationLease, lease)) _generationLease = null;
      },
    );
    _generationLease = lease;
    model.addListener(lease.check);
    lease.observe(access.revoked);
    if (raw?.cancellationToken case final cancellation?) {
      lease.observe(cancellation.whenCancelled);
    }
    return lease;
  }

  /// 权限全开后只校验会话租约，[permission] 保留为调用点标注。
  void _require(NyxPluginAccess access, String permission) => _check(access);

  TableRepository _repositoryFor(NyxPluginAccess access) {
    _check(access);
    if (_repository case final repository?) return repository;
    final repository = _tables();
    _repository = repository;
    _tableChanges = repository
        .watchChanges(sessionId)
        .listen(
          (event) {
            if (!isCurrent) return;
            eventBus.publish('tables.changed', sessionId, {
              'tableId': event.tableId,
              'revision': event.revision,
              'kind': event.kind.name,
              'affectedRowIds': event.affectedRowIds,
            });
          },
          onError: (Object _) {
            // 后续操作仍由仓库返回可处理的读取或写入错误。
          },
        );
    return repository;
  }

  Map<String, ({int index, int count, String? turnId})> _selectedSwipeSnapshot(
    ChatMessageStream stream,
  ) {
    final turnIds = {
      for (final link in stream.turnLinks)
        link.assistantMessageId: link.state.id,
    };
    return {
      for (final message in stream.messages)
        message.id: (
          index: message.swipeId,
          count: message.swipes.length,
          turnId: turnIds[message.id],
        ),
    };
  }

  void _snapshotSelectedSwipes() {
    final stream = model.currentSession!.messageStream;
    if (identical(stream, _observedSwipeStream)) return;
    _observedSwipeStream = stream;
    _selectedSwipes
      ..clear()
      ..addAll(_selectedSwipeSnapshot(stream));
  }

  void _publishSelectedSwipeChanges() {
    // 生成中的候选是临时投影，不能撤回本次请求已经捕获的插件提示。
    if (model.busy) {
      _snapshotSelectedSwipes();
      return;
    }
    final stream = model.currentSession!.messageStream;
    if (identical(stream, _observedSwipeStream)) return;
    final current = _selectedSwipeSnapshot(stream);
    final previous = Map.of(_selectedSwipes);
    // 先更新基线，再发布可能同步触发监听器的事件。
    _observedSwipeStream = stream;
    _selectedSwipes
      ..clear()
      ..addAll(current);
    for (final entry in current.entries) {
      final from = previous[entry.key];
      final to = entry.value;
      if (from == null ||
          (from.index == to.index && from.count <= to.count) ||
          from.turnId != to.turnId) {
        continue;
      }
      eventBus.publish('chat.swipe.changed', sessionId, {
        'messageId': entry.key,
        if (to.turnId != null) 'turnId': to.turnId,
        'fromSwipe': from.index,
        'toSwipe': to.index,
      });
    }
  }

  void _onChatChanged() {
    if (!identical(model.currentSession, _session) ||
        model.sessionId != sessionId) {
      dispose();
      return;
    }
    if (!isCurrent) {
      _snapshotSelectedSwipes();
      return;
    }
    _publishSelectedSwipeChanges();
    final accepted = model.acceptedTurnSerial;
    final acceptedId = model.acceptedTurnId;
    final completed = model.completedReplySerial;
    final completedId = model.completedReplyTurnId;
    if (accepted != _accepted) {
      _accepted = accepted;
      eventBus.publish('chat.message.accepted', sessionId, {
        'serial': accepted,
        'turnId': ?acceptedId,
      });
    }
    if (completed != _completed) {
      _completed = completed;
      eventBus.publish('chat.reply.completed', sessionId, {
        'serial': completed,
        'turnId': ?completedId,
      });
      unawaited(_runReplyProcessors(completed, completedId));
    }
  }

  /// 回复已保存后依次调用回复处理器；单个处理器失败不影响后续处理器和聊天。
  Future<void> _runReplyProcessors(int serial, String? turnId) async {
    final processors = registry.replyProcessors;
    if (processors.isEmpty) return;
    final last = model.currentSession!.messageStream.messages
        .where((message) => message.role.value == 'assistant')
        .lastOrNull;
    final reply = NyxReplyContext(
      sessionId: sessionId,
      serial: serial,
      turnId: turnId,
      messageId: last?.id,
      text: last?.mes,
    );
    for (final item in processors) {
      if (!isCurrent) return;
      try {
        await item.value.onReply(reply);
      } on Object {
        continue;
      }
    }
  }

  @override
  Map<String, Object?> captureActionContext(
    NyxPluginAccess access,
    Map<String, Object?> contextData,
  ) {
    _check(access);
    final messageId = contextData['sourceMessageId'];
    if (messageId == null) return contextData;
    _require(access, 'chat.read');
    final swipeIndex = contextData['sourceSwipeIndex'];
    final text = contextData['rawText'];
    if (messageId is! String || swipeIndex is! int || text is! String) {
      throw const FormatException('缺少消息来源');
    }
    final session = model.currentSession!;
    final stream = session.messageStream;
    final index = stream.indexOfId(messageId);
    final message = index < 0 ? null : stream.messageAt(index);
    if (message == null ||
        message.hidden ||
        message.candidateIdAt(swipeIndex) == null ||
        message.swipes[swipeIndex] != text) {
      throw StateError('来源消息已变化，请重新打开操作');
    }
    final candidateId = message.candidateIdAt(swipeIndex)!;
    final previousId = contextData['sourceCandidateId'];
    final previousRevision = contextData['sourceSessionRevision'];
    if ((previousId != null && previousId != candidateId) ||
        (previousRevision != null && previousRevision != session.revision)) {
      throw StateError('来源候选已变化，请重新打开操作');
    }
    return VariableValues({
      ...contextData,
      'sourceCandidateId': candidateId,
      'sourceSessionRevision': session.revision,
    }).entries;
  }

  @override
  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
  }) async {
    _check(access);
    RangeError.checkValueInInterval(limit, 1, 1024, 'limit');
    final messages = [
      for (final message in model.currentSession!.messageStream.messages)
        NyxPluginMessage(
          id: message.id,
          role: message.role.value,
          text: message.mes,
          swipeIndex: message.swipeId,
          hidden: message.hidden,
          swipes: message.swipes,
        ),
    ];
    return List.unmodifiable(
      messages.skip((messages.length - limit).clamp(0, messages.length)),
    );
  }

  @override
  Future<void> setDraft(NyxPluginAccess access, String text) async {
    _check(access);
    if (text.length > maxDraftLength) throw const FormatException('草稿过长');
    model.setDraft(text);
  }

  @override
  Future<TableDocument?> tableSnapshot(
    NyxPluginAccess access,
    String table,
  ) async {
    final snapshot = await _repositoryFor(access).getTable(sessionId, table);
    _check(access);
    return snapshot;
  }

  @override
  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  ) async => List.unmodifiable(
    (await tableSnapshot(access, table))?.rows.map((row) => row.cells) ??
        const <Map<String, Object?>>[],
  );

  @override
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    final snapshot = await tableSnapshot(access, table);
    if (snapshot == null) throw StateError('目标表不存在');
    final operations = <TableBatchOp>[
      for (final row in snapshot.rows) TableBatchOp.deleteRow(rowId: row.rowId),
      for (final cells in rows)
        TableBatchOp.insertRow(rowId: newOpaqueId(), cells: cells),
    ];
    if (operations.isEmpty) return;
    await reviewTableDraft(
      access,
      TableExtractionDraft(
        id: newOpaqueId(),
        sessionId: sessionId,
        tableId: table,
        expectedRevision: snapshot.revision,
        operations: operations,
      ),
    );
  }

  @override
  Future<void> openTables(NyxPluginAccess access) async {
    _require(access, 'tables.read');
    final repository = _repositoryFor(access);
    final session = model.currentSession!;
    var open = true;
    ({TableDocument table, ChatMessageRecord source, TableApprovalGuard guard})?
    captured;

    TableApprovalGuard? captureSource(TableDocument table) {
      _check(access);
      final token = model.captureSettings();
      if (token == null ||
          !model.canManageSession(sessionId) ||
          table.sessionId != sessionId) {
        return null;
      }
      final source = session.messageStream.messages.reversed
          .where(
            (message) =>
                !message.hidden &&
                message.role == ChatMessageRole.assistant &&
                message.mes.trim().isNotEmpty,
          )
          .firstOrNull;
      if (source == null) return null;
      TableApprovalContext readCurrent() {
        final stream = session.messageStream;
        final latest = stream.messageAt(stream.indexOfId(source.id));
        return (
          sessionId: session.id,
          sessionRevision: session.revision,
          source: latest == null || latest.hidden
              ? null
              : (
                  messageId: latest.id,
                  swipeIndex: latest.swipeId,
                  candidateValue: latest.mes,
                ),
        );
      }

      final guard = TableApprovalGuard(
        expected: readCurrent(),
        readCurrent: readCurrent,
        isLeaseCurrent: () =>
            open &&
            isCurrent &&
            access.isCurrent &&
            model.isSettingsCurrent(token),
        sourceCandidateId: source.candidateIdAt(source.swipeId),
        readCurrentCandidateId: () {
          final stream = session.messageStream;
          final latest = stream.messageAt(stream.indexOfId(source.id));
          return latest == null || latest.hidden
              ? null
              : latest.candidateIdAt(latest.swipeId);
        },
      );
      captured = (table: table, source: source, guard: guard);
      return guard;
    }

    try {
      await _present<void>(
        access,
        MaterialPageRoute<void>(
          builder: (_) => TablesPage(
            repository: repository,
            sessionId: sessionId,
            captureApprovalGuard: captureSource,
            extractor: (table) async {
              _require(access, 'tables.write');
              _require(access, 'chat.read');
              final current = captured;
              if (current == null || !identical(current.table, table)) {
                throw StateError('提取来源已变化，请重新提取');
              }
              final source = current.source;
              final draft = const TableExtractionService().extract(
                snapshot: table,
                text: source.mes,
                sourceMessageId: source.id,
                sourceSwipeIndex: source.swipeId,
                sourceCandidateValue: source.mes,
                sourceCandidateId: current.guard.sourceCandidateId,
                sourceSessionRevision: current.guard.expected.sessionRevision,
              );
              if (!current.guard.isCurrentFor(draft)) {
                throw StateError('来源消息或会话已变化，请重新提取');
              }
              return (
                operations: draft.operations,
                sourceMessageId: draft.sourceMessageId,
                sourceSwipeIndex: draft.sourceSwipeIndex,
                sourceCandidateId: draft.sourceCandidateId,
                sourceSessionRevision: draft.sourceSessionRevision,
              );
            },
          ),
        ),
      );
    } finally {
      open = false;
      captured = null;
    }
  }

  @override
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) async {
    _require(access, 'tables.write');
    if (draft.sessionId != sessionId) throw StateError('表格草稿不属于当前会话');
    if (_reviewing) throw StateError('请先完成当前表格审阅');
    final repository = _repositoryFor(access);
    if (repository is! TableApprovalRepository) {
      throw const TableRepositoryException(
        TableRepositoryIssue.unavailable,
        '当前表格存储无法审批草稿',
      );
    }
    final session = model.currentSession!;
    final token = model.captureSettings()!;
    final sourceId = draft.sourceMessageId;
    final candidateId = draft.sourceCandidateId;
    TableApprovalSource? readSource() {
      if (sourceId == null) return null;
      final stream = session.messageStream;
      final index = stream.indexOfId(sourceId);
      final message = index < 0 ? null : stream.messageAt(index);
      if (message == null || message.hidden) return null;
      final candidate = candidateId == null
          ? message.swipeId
          : message.candidateIds.indexOf(candidateId);
      if (candidate < 0) return null;
      return (
        messageId: message.id,
        swipeIndex: candidate,
        candidateValue: message.swipes[candidate],
      );
    }

    TableApprovalContext readCurrent() => (
      sessionId: session.id,
      sessionRevision: session.revision,
      source: readSource(),
    );

    final expected = readCurrent();
    final guard = TableApprovalGuard(
      expected: expected,
      readCurrent: readCurrent,
      isLeaseCurrent: () =>
          _reviewing &&
          isCurrent &&
          access.isCurrent &&
          model.isSettingsCurrent(token),
      sourceCandidateId: candidateId,
      readCurrentCandidateId: () {
        final source = readSource();
        if (source == null) return null;
        final stream = session.messageStream;
        final message = stream.messageAt(stream.indexOfId(source.messageId));
        return message?.candidateIdAt(source.swipeIndex);
      },
    );
    const stale = TableRepositoryException(
      TableRepositoryIssue.approvalStale,
      '来源消息或会话已变化，请重新提取',
    );
    _reviewing = true;
    try {
      // 固定行 ID 和来源原文，预览与提交使用同一份草稿。
      draft = TableExtractionDraft(
        id: draft.id,
        sessionId: draft.sessionId,
        tableId: draft.tableId,
        expectedRevision: draft.expectedRevision,
        sourceMessageId: draft.sourceMessageId,
        sourceSwipeIndex: draft.sourceSwipeIndex,
        sourceCandidateId: draft.sourceCandidateId,
        sourceSessionRevision: draft.sourceSessionRevision,
        sourceCandidateValue: draft.sourceCandidateValue,
        operations: draft.operations.map(
          (op) => op.kind == TableBatchOpKind.insertRow && op.rowId == null
              ? TableBatchOp.insertRow(
                  rowId: newOpaqueId(),
                  cells: op.cells,
                  sourceMessageId: op.sourceMessageId,
                  sourceSwipeIndex: op.sourceSwipeIndex,
                )
              : op,
        ),
      );
      if (!guard.isCurrentFor(draft)) throw stale;
      final snapshot = await tableSnapshot(access, draft.tableId);
      if (snapshot == null) throw StateError('目标表不存在');
      if (!guard.isCurrentFor(draft)) throw stale;
      const TableExtractionService().preview(snapshot, draft);
      late final DialogRoute<TableDocument> route;
      final approval = guard.withLease(() => route.isActive);
      route = DialogRoute<TableDocument>(
        context: _context(),
        barrierDismissible: false,
        builder: (_) => _ChatTableDraftReview(
          snapshot: snapshot,
          draft: draft,
          submit: () => (repository as TableApprovalRepository).approveDraft(
            draft,
            guard: approval,
          ),
        ),
      );
      return await _present<TableDocument>(access, route);
    } finally {
      _reviewing = false;
    }
  }

  Future<T?> _present<T>(
    NyxPluginAccess access,
    Route<T> route, {
    Future<void>? cancelled,
  }) async {
    _check(access);
    final navigator = Navigator.of(_context());
    bool finished = false;
    void close() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!finished && navigator.mounted && route.isActive) {
          navigator.removeRoute(route);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    _closeRoutes.add(close);
    final revoked = access.revoked.asStream().listen((_) => close());
    final cancellation = cancelled?.asStream().listen((_) => close());
    try {
      final result = await navigator.push(route);
      _check(access);
      return result;
    } finally {
      finished = true;
      _closeRoutes.remove(close);
      // 取消只清理监听，同步生效；等待其返回会把浮层结果拖到订阅所在的
      // 根 zone，阻塞 fake async 中等待结果的调用方。
      unawaited(revoked.cancel());
      unawaited(cancellation?.cancel());
    }
  }

  @override
  Future<String?> generate(NyxPluginAccess access, String prompt) async {
    final lease = _openGeneration(access);
    try {
      final authorization = await _authorizeGeneration(
        access,
        token: lease.token,
        revision: lease.revision,
        requestCurrent: () => lease.isCurrent,
        confirm: () async =>
            await _present<bool>(
              access,
              DialogRoute<bool>(
                context: _context(),
                builder: (context) => AlertDialog(
                  title: const Text('允许本次生成？'),
                  content: SingleChildScrollView(
                    child: Text('仅发送以下提示词：\n\n$prompt'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('生成'),
                    ),
                  ],
                ),
              ),
              cancelled: lease.cancelled,
            ) ==
            true,
      );
      lease.authorization = authorization;
      lease.requireCurrent();
      final builtin = identical(
        _registrations[access.pluginId]?.release,
        tableTrackerRelease,
      );
      final grant = model.currentSession!.pluginGrants
          .where(
            (grant) =>
                grant.id == access.pluginId && grant.digest == access.digest,
          )
          .firstOrNull;
      lease.started = true;
      final operation = builtin
          ? model.startBuiltinTableGeneration(
              authorization: authorization,
              token: lease.token,
              expectedRevision: lease.revision,
              input: prompt,
              isRendererCurrent: () => authorization.isCurrent,
            )
          : grant == null
          ? null
          : model.startPluginGeneration(
              authorization: authorization,
              token: lease.token,
              grant: grant,
              expectedRevision: lease.revision,
              input: prompt,
              rawMessages: [
                ChatMessage(role: ChatMessageRole.user, content: prompt),
              ],
              isRendererCurrent: () => authorization.isCurrent,
            );
      if (operation == null) throw StateError('当前会话暂时无法生成');
      lease.cancelOperation = operation.cancel;
      lease.check();
      final result = await operation.result;
      lease.requireCurrent();
      if (!authorization.isCurrent) {
        throw const PluginGenerationPolicyException(
          PluginGenerationPolicyIssue.stale,
        );
      }
      return result;
    } on PluginGenerationPolicyException catch (error) {
      if (error.issue == PluginGenerationPolicyIssue.declined) return null;
      rethrow;
    } finally {
      lease.dispose();
    }
  }

  @override
  Future<List<int>> readAsset(
    NyxPluginAccess access,
    String relativePath,
  ) async {
    _check(access);
    final scriptAsset = _scriptAssets[access.pluginId];
    if (scriptAsset != null) {
      final bytes = await scriptAsset(relativePath);
      _check(access);
      return List<int>.unmodifiable(bytes);
    }
    final repository = packages;
    if (repository == null) throw UnsupportedError('宿主未提供插件资产仓库');
    final bytes = await repository.readFile(
      access.pluginId,
      access.digest,
      relativePath,
    );
    _check(access);
    return bytes;
  }

  @override
  Future<Object?> readVariable(NyxPluginAccess access, String key) async {
    _require(access, 'variables.read');
    VariableValues.checkKey(key);
    // 单键与 readScope(chat) 共用存储值，不能将 MVU 投影混入读改写基础。
    return model.currentSession!.messageStream.chatVariables[key];
  }

  @override
  Future<void> writeVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) async {
    _require(access, 'variables.write');
    VariableValues.checkKey(key);
    final safe = VariableValues({key: value}).entries;
    final session = model.currentSession!;
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final result = _sessionVariableWriter.prepareChat(
          session,
          (current) => {...current, key: safe[key]},
          isCurrent: () => isCurrent && access.isCurrent,
        );
        await _saveVariableCandidate(access, result);
      },
      isCurrent: () => isCurrent && access.isCurrent,
      revoked: access.revoked,
    );
  }

  /// 固定读取时的会话、角色、消息与候选；异步脚本只在队列外计算。
  @override
  Future<NyxPluginVariableTransaction> captureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    final session = model.currentSession!;
    final revision = session.revision;
    final characterId = session.promptCharacter.id;
    final target =
        scope == NyxVariableScope.message || scope == NyxVariableScope.swipe
        ? _boundPluginMessage(session.messageStream)
        : null;
    final messageId = target?.id;
    final candidateId = target == null
        ? null
        : target.candidateIds[target.swipeId];
    void checkOwner({bool checkRevision = true}) {
      _check(access);
      if (!identical(model.currentSession, session) ||
          (checkRevision && session.revision != revision) ||
          (scope == NyxVariableScope.character &&
              session.promptCharacter.id != characterId)) {
        throw StateError('变量所属会话或角色已变化，请重新读取后重试');
      }
      if (scope == NyxVariableScope.message ||
          scope == NyxVariableScope.swipe) {
        final current = _boundPluginMessage(session.messageStream);
        if (current == null ||
            current.id != messageId ||
            current.candidateIds[current.swipeId] != candidateId) {
          throw StateError('变量所属消息或候选已变化，请重新读取后重试');
        }
      }
    }

    final before = VariableValues(await readScope(access, scope)).entries;
    checkOwner();
    return NyxPluginVariableTransaction(
      values: before,
      commit: (next, checkCurrent) async {
        void check() {
          checkCurrent();
          checkOwner();
        }

        bool current() {
          try {
            checkCurrent();
            // 旧版本在变换前校验，保存仍走 CAS；提交后只校验租约与 owner，
            // 不能把本次成功写入引起的 revision 递增误判为事务失效。
            checkOwner(checkRevision: false);
            return true;
          } on Object {
            return false;
          }
        }

        check();
        await mutateScopeVariables(access, scope, (values) {
          check();
          if (jsonEncode(values) != jsonEncode(before)) {
            throw StateError('变量已变化，请重新读取后重试');
          }
          return next;
        }, isTransactionCurrent: current);
      },
    );
  }

  /// 同步读取并变换基础值；原会话 revision 和租约在保存发布时再次校验。
  @override
  Future<void> mutateChatVariables(
    NyxPluginAccess access,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    final session = model.currentSession!;
    bool current() =>
        isCurrent && access.isCurrent && (isTransactionCurrent?.call() ?? true);
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final result = _sessionVariableWriter.prepareChat(
          session,
          mutate,
          isCurrent: current,
        );
        await _saveVariableCandidate(
          access,
          result,
          isTransactionCurrent: isTransactionCurrent,
        );
      },
      isCurrent: current,
      revoked: access.revoked,
    );
  }

  @override
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _require(access, 'variables.read');
    final session = model.currentSession!;
    final stream = session.messageStream;
    switch (scope) {
      case NyxVariableScope.chat:
        return Map.unmodifiable(stream.chatVariables);
      case NyxVariableScope.character:
        final character = session.promptCharacter;
        if (!character.isLibraryManaged) {
          // 只有会话角色本身有冻结的会话副本；群聊其他成员没有权威表。
          return character.id == session.character.id
              ? Map.unmodifiable(stream.characterVariables)
              : const <String, Object?>{};
        }
        final snapshot = await model.readVariableScope(
          NyxVariableScope.character,
        );
        _check(access);
        return snapshot;
      case NyxVariableScope.global:
        final snapshot = await model.readVariableScope(NyxVariableScope.global);
        _check(access);
        return snapshot;
      case NyxVariableScope.message:
      case NyxVariableScope.swipe:
        final target = _boundPluginMessage(stream);
        if (target == null) throw StateError('当前会话没有可绑定的消息或 swipe');
        return Map.unmodifiable(target.selectedVariables);
    }
  }

  @override
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) async {
    _require(access, 'variables.write');
    final session = model.currentSession!;
    final safe = VariableValues(values).entries;
    switch (scope) {
      case NyxVariableScope.global:
      case NyxVariableScope.character:
        final character = session.promptCharacter;
        if (scope == NyxVariableScope.character &&
            !character.isLibraryManaged) {
          if (character.id != session.character.id) {
            throw StateError('当前发言角色没有变量持久化仓库');
          }
          await _sessionVariableWriter.serialize(
            session,
            () async {
              _requireSessionVariableWrite(access);
              final result = _sessionVariableWriter.prepareCharacter(
                session,
                (_) => safe,
                isCurrent: () => isCurrent && access.isCurrent,
              );
              await _saveVariableCandidate(access, result);
            },
            isCurrent: () => isCurrent && access.isCurrent,
            revoked: access.revoked,
          );
          return;
        }
        await _sessionVariableWriter.serializeScope<void>(
          _scopeQueueKey(session, scope),
          () => model.replaceSharedPluginVariableScope(
            sessionId,
            scope,
            safe,
            isCurrent: () => isCurrent && access.isCurrent,
            revoked: access.revoked,
          ),
          isCurrent: () => isCurrent && access.isCurrent,
          revoked: access.revoked,
        );
        _check(access);
        return;
      case NyxVariableScope.chat:
        await _sessionVariableWriter.serialize(
          session,
          () async {
            _requireSessionVariableWrite(access);
            final result = _sessionVariableWriter.prepareChat(
              session,
              (_) => safe,
              isCurrent: () => isCurrent && access.isCurrent,
            );
            await _saveVariableCandidate(access, result);
          },
          isCurrent: () => isCurrent && access.isCurrent,
          revoked: access.revoked,
        );
        return;
      case NyxVariableScope.message:
      case NyxVariableScope.swipe:
        final target = _boundPluginMessage(session.messageStream);
        if (target == null) {
          throw StateError('当前会话没有可绑定的消息或 swipe');
        }
        final candidateId = target.candidateIds[target.swipeId];
        await _sessionVariableWriter.serialize(
          session,
          () async {
            _requireSessionVariableWrite(access);
            final result = _sessionVariableWriter.prepareMessage(
              session,
              target.id,
              candidateId,
              (_) => safe,
              isCurrent: () => isCurrent && access.isCurrent,
            );
            await _saveVariableCandidate(access, result);
          },
          isCurrent: () => isCurrent && access.isCurrent,
          revoked: access.revoked,
        );
        return;
    }
  }

  /// 共享作用域经仓库 CAS；会话作用域在同一队列内读取、变换并保存。
  @override
  Future<void> mutateScopeVariables(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.read');
    _require(access, 'variables.write');
    bool current() =>
        isCurrent && access.isCurrent && (isTransactionCurrent?.call() ?? true);
    if (!current()) throw StateError('变量事务已失效');
    if (scope == NyxVariableScope.chat) {
      await mutateChatVariables(
        access,
        mutate,
        isTransactionCurrent: isTransactionCurrent,
      );
      return;
    }
    final session = model.currentSession!;
    final character = session.promptCharacter;
    if (scope == NyxVariableScope.global ||
        (scope == NyxVariableScope.character && character.isLibraryManaged)) {
      await _sessionVariableWriter.serializeScope<void>(
        _scopeQueueKey(session, scope),
        () => model.mutateSharedPluginVariableScope(
          sessionId,
          scope,
          (values) => _sessionVariableWriter.transformShared(
            session,
            values,
            mutate,
            isCurrent: current,
          ),
          isCurrent: current,
          revoked: access.revoked,
        ),
        isCurrent: current,
        revoked: access.revoked,
      );
      _check(access);
      return;
    }
    final target =
        scope == NyxVariableScope.message || scope == NyxVariableScope.swipe
        ? _boundPluginMessage(session.messageStream)
        : null;
    final candidateId = target == null
        ? null
        : target.candidateIds[target.swipeId];
    await _sessionVariableWriter.serialize(
      session,
      () async {
        _requireSessionVariableWrite(access);
        final SessionVariableWriteResult result;
        switch (scope) {
          case NyxVariableScope.character:
            if (character.id != session.character.id) {
              throw StateError('当前发言角色没有变量持久化仓库');
            }
            result = _sessionVariableWriter.prepareCharacter(
              session,
              mutate,
              isCurrent: current,
            );
          case NyxVariableScope.message:
          case NyxVariableScope.swipe:
            if (target == null || candidateId == null) {
              throw StateError('当前会话没有可绑定的消息或 swipe');
            }
            result = _sessionVariableWriter.prepareMessage(
              session,
              target.id,
              candidateId,
              mutate,
              isCurrent: current,
            );
          case NyxVariableScope.chat:
          case NyxVariableScope.global:
            throw StateError('该作用域由独立写入端口处理');
        }
        await _saveVariableCandidate(
          access,
          result,
          isTransactionCurrent: isTransactionCurrent,
        );
      },
      isCurrent: current,
      revoked: access.revoked,
    );
  }

  String _scopeQueueKey(ChatSession session, NyxVariableScope scope) =>
      '${scope.name}:${scope == NyxVariableScope.character ? session.promptCharacter.id : session.id}';

  void _requireSessionVariableWrite(NyxPluginAccess access) {
    _require(access, 'variables.write');
    if (!model.canManageSession(sessionId) || !model.canEditMessages) {
      throw StateError('当前会话暂时无法修改变量');
    }
  }

  Future<void> _saveVariableCandidate(
    NyxPluginAccess access,
    SessionVariableWriteResult result, {
    bool Function()? isTransactionCurrent,
  }) async {
    _require(access, 'variables.write');
    if (!await model.saveSessionVariables(
      result.session,
      stream: result.stream,
      expectedRevision: result.expectedRevision,
      isCurrent: () =>
          isCurrent &&
          access.isCurrent &&
          (isTransactionCurrent?.call() ?? true),
    )) {
      throw StateError('无法保存会话变量，请重试保存');
    }
    _check(access);
    model.invalidateNativePluginInputs();
  }

  ChatMessageRecord? _boundPluginMessage(ChatMessageStream stream) => stream
      .messages
      .reversed
      .where((message) => message.role != ChatMessageRole.system)
      .firstOrNull;

  @override
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) async {
    _require(access, 'prompt.write');
    promptInjectionLedger.inject(access, injection);
    _observePromptLease(access);
    model.invalidateNativePluginInputs();
  }

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) async {
    _require(access, 'prompt.write');
    if (promptInjectionLedger.uninject(access, key)) {
      model.invalidateNativePluginInputs();
    }
  }

  List<NyxPromptInjection> activePromptInjections({
    bool includeEphemeral = true,
  }) => isCurrent
      ? promptInjectionLedger.activeInjections(
          includeEphemeral: includeEphemeral,
        )
      : const [];

  void _observePromptLease(NyxPluginAccess access) {
    if (!_promptLeases.add(access)) return;
    unawaited(
      access.revoked.then((_) {
        if (promptInjectionLedger.revoke(access) && isCurrent) {
          model.invalidateNativePluginInputs();
        }
      }),
    );
  }

  @override
  Future<NyxPluginMessage> insertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  }) async {
    _require(access, 'chat.write');
    final result = await model.insertNativeMessage(
      sessionId,
      message,
      beforeIndex: beforeIndex,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
    return result;
  }

  @override
  Future<NyxPluginMessage> updateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  ) async {
    _require(access, 'chat.write');
    final result = await model.updateNativeMessage(
      sessionId,
      messageId,
      message,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
    return result;
  }

  @override
  Future<void> deleteMessage(NyxPluginAccess access, String messageId) async {
    _require(access, 'chat.write');
    await model.deleteNativeMessage(
      sessionId,
      messageId,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
  }

  @override
  Future<void> setMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  ) async {
    _require(access, 'chat.write');
    await model.setNativeMessageHidden(
      sessionId,
      messageId,
      hidden,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
  }

  @override
  Future<void> selectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  ) async {
    _require(access, 'chat.write');
    await model.selectNativeSwipe(
      sessionId,
      messageId,
      swipeIndex,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
  }

  @override
  Future<void> addSwipe(
    NyxPluginAccess access,
    String messageId,
    String text,
  ) async {
    _require(access, 'chat.write');
    await model.addNativeSwipe(
      sessionId,
      messageId,
      text,
      isCurrent: () => isCurrent && access.isCurrent,
    );
    _check(access);
  }

  @override
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _require(access, 'chat.generate');
    final result = await streamRaw(access, request).join();
    _check(access);
    return result;
  }

  @override
  Future<NyxGenerationResult?> requestRawDetailed(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _require(access, 'chat.generate');
    final lease = _openGeneration(access, raw: request);
    lease.cancelOperation = request.cancellationToken?.cancel;
    try {
      final authorization = await _authorizeGeneration(
        access,
        token: lease.token,
        revision: lease.revision,
        requestCurrent: () => lease.isCurrent,
        confirm: () => _confirmRawGeneration(access, request, lease),
      );
      lease.authorization = authorization;
      lease.requireCurrent();
      lease.started = true;
      final text = StringBuffer();
      final reasoning = StringBuffer();
      ChatCompleted? completed;
      await for (final event in model.streamNativeRawDetailed(
        sessionId,
        request,
        authorization: authorization,
        token: lease.token,
        isCurrent: () => lease.isCurrent,
        revoked: access.revoked,
      )) {
        lease.requireCurrent();
        switch (event) {
          case ChatTextDelta(text: final chunk):
            text.write(chunk);
          case ChatReasoningDelta(text: final thought):
            reasoning.write(thought);
          case ChatCompleted():
            completed = event;
        }
      }
      lease.requireCurrent();
      final finish = completed;
      if (finish == null) throw StateError('原始生成未完成');
      final content = text.toString();
      Object? decoded;
      if (request.options.jsonSchema != null &&
          finish.reason == ChatFinishReason.stop &&
          finish.toolCalls.isEmpty) {
        try {
          decoded = jsonDecode(content);
        } on FormatException {
          throw const ChatFailure(ChatFailureKind.invalidResponse);
        }
      }
      return NyxGenerationResult(
        text: content,
        reasoning: reasoning.toString(),
        toolCalls: finish.toolCalls,
        finishReason: switch (finish.reason) {
          ChatFinishReason.stop => finish.providerFinishReason ?? 'stop',
          ChatFinishReason.length => 'length',
          ChatFinishReason.contentFilter => 'content_filter',
        },
        json: decoded,
      );
    } on PluginGenerationPolicyException catch (error) {
      if (error.issue == PluginGenerationPolicyIssue.declined) return null;
      rethrow;
    } finally {
      lease.dispose();
    }
  }

  Future<bool> _confirmRawGeneration(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
    _ChatNativeGenerationLease lease,
  ) async {
    final preview = [
      if (request.systemPrompt != null &&
          request.systemPrompt!.trim().isNotEmpty)
        '系统：\n${request.systemPrompt!.trim()}',
      for (final message in request.messages)
        '${message.role}：\n${message.text}',
      if (!request.options.isEmpty)
        '生成格式与工具：\n${jsonEncode(request.options.toRequestBody())}',
    ].join('\n\n');
    final approved = await _present<bool>(
      access,
      DialogRoute<bool>(
        context: _context(),
        builder: (context) => AlertDialog(
          title: const Text('允许本次原生生成？'),
          content: SingleChildScrollView(child: Text('仅发送以下内容：\n\n$preview')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('生成'),
            ),
          ],
        ),
      ),
      cancelled: lease.cancelled,
    );
    _check(access);
    return approved == true;
  }

  @override
  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) {
    _require(access, 'chat.generate');
    late final StreamController<String> controller;
    StreamSubscription<String>? subscription;
    _ChatNativeGenerationLease? lease;
    var stopped = false;

    Future<void> run() async {
      try {
        final activeLease = _openGeneration(access, raw: request);
        lease = activeLease;
        activeLease.cancelOperation = request.cancellationToken?.cancel;
        final authorization = await _authorizeGeneration(
          access,
          token: activeLease.token,
          revision: activeLease.revision,
          requestCurrent: () => activeLease.isCurrent,
          confirm: () => _confirmRawGeneration(access, request, activeLease),
        );
        activeLease.authorization = authorization;
        activeLease.requireCurrent();
        activeLease.started = true;
        final source = model.streamNativeRaw(
          sessionId,
          request,
          authorization: authorization,
          token: activeLease.token,
          isCurrent: () => activeLease.isCurrent,
          revoked: access.revoked,
        );
        subscription = source.listen(
          (chunk) {
            if (stopped) return;
            try {
              activeLease.requireCurrent();
              controller.add(chunk);
            } catch (error, stack) {
              stopped = true;
              controller.addError(error, stack);
              unawaited(controller.close());
              unawaited(subscription?.cancel());
              activeLease.dispose();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (stopped) return;
            stopped = true;
            controller.addError(error, stack);
            unawaited(controller.close());
            activeLease.dispose();
          },
          onDone: () {
            if (stopped) return;
            try {
              activeLease.requireCurrent();
              stopped = true;
              unawaited(controller.close());
            } catch (error, stack) {
              stopped = true;
              controller.addError(error, stack);
              unawaited(controller.close());
            } finally {
              activeLease.dispose();
            }
          },
        );
        if (stopped) unawaited(subscription?.cancel());
        if (controller.isPaused) subscription?.pause();
      } on PluginGenerationPolicyException catch (error, stack) {
        if (!stopped) {
          stopped = true;
          if (error.issue != PluginGenerationPolicyIssue.declined) {
            controller.addError(error, stack);
          }
          unawaited(controller.close());
        }
        lease?.dispose();
      } catch (error, stack) {
        if (!stopped) {
          stopped = true;
          controller.addError(error, stack);
          unawaited(controller.close());
        }
        lease?.dispose();
      }
    }

    controller = StreamController<String>(
      onListen: () => unawaited(run()),
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      sync: true,
      onCancel: () async {
        stopped = true;
        lease?.dispose(cancel: true);
        await subscription?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<NyxPluginResourceSnapshot> readResources(
    NyxPluginAccess access,
  ) async {
    _require(access, 'resources.read');
    final selection = model.currentSession!.resources;
    final catalog = await _loadResources(access, selection);
    _check(access);
    if (model.currentSession!.resources != selection) {
      throw StateError('当前会话资源已变化');
    }
    return NyxPluginResourceSnapshot(
      worldbookEntries: [
        for (final book in catalog.worldbooks.where(
          (item) =>
              selection.worldbookIds.contains(item.id) ||
              item.id == selection.characterWorldbookId,
        ))
          for (final entry in book.entries)
            {
              'id': entry.id,
              'name': entry.name,
              'content': entry.content,
              'worldbookId': book.id,
              'revision': book.revision,
              'keys': entry.keys,
              'secondaryKeys': entry.secondaryKeys,
              'enabled': entry.enabled,
              'constant': entry.constant,
              'position': entry.position.name,
              'depth': entry.depth,
              'order': entry.order,
              'role': entry.role.name,
            },
      ],
      regexState: {
        'ruleIds': selection.regexRuleIds,
        'rules': [
          for (final rule in catalog.regexRules.where(
            (item) => selection.regexRuleIds.contains(item.id),
          ))
            {
              'id': rule.id,
              'name': rule.name,
              'pattern': rule.pattern,
              'replacement': rule.replacement,
              'enabled': rule.enabled,
              'revision': rule.revision,
              'scope': rule.scope.name,
              'placements': [
                for (final placement in rule.placements) placement.name,
              ],
              'minDepth': rule.minDepth,
              'maxDepth': rule.maxDepth,
              'runOnEdit': rule.runOnEdit,
            },
        ],
      },
    );
  }

  Future<ResourceCatalogSnapshot> _loadResources(
    NyxPluginAccess access,
    ChatResourceSelection selection,
  ) async {
    _check(access);
    final repository = model.resources;
    if (repository == null) throw UnsupportedError('当前聊天未提供资源目录');
    final session = model.currentSession!;
    final snapshot = await repository.loadForCharacter(
      characterId: session.character.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(access);
    return snapshot;
  }

  @override
  Future<void> requestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  ) async {
    _require(access, 'resources.write');
    if (model.resources == null) throw UnsupportedError('当前聊天未提供资源目录');
    final token = model.captureSettings();
    if (token == null || token.sessionId != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final session = model.currentSession!;
    final previous = session.resources;
    var selection = previous;
    for (final entry in overrides.entries) {
      switch (entry.key) {
        case 'worldbookIds':
          selection = selection.withIds(
            ResourceKind.worldbook,
            _stringIds(entry.value),
          );
        case 'regexRuleIds':
          selection = selection.withIds(
            ResourceKind.regex,
            _stringIds(entry.value),
          );
        case 'characterWorldbookId':
          selection = selection.withCharacterWorldbook(entry.value as String?);
        case 'presetId':
          selection = selection.withPreset(
            entry.value == null ? ChatPresetMode.none : ChatPresetMode.selected,
            entry.value as String?,
          );
        default:
          throw FormatException('不支持的会话资源覆盖：${entry.key}');
      }
    }
    final catalog = await _loadResources(access, selection);
    _check(access);
    if (!model.isSettingsCurrent(token) || session.resources != previous) {
      throw StateError('当前会话资源已变化');
    }
    if (selection.worldbookIds.any(
          (id) => !catalog.worldbooks.any((book) => book.id == id),
        ) ||
        (selection.characterWorldbookId != null &&
            !catalog.worldbooks.any(
              (book) => book.id == selection.characterWorldbookId,
            )) ||
        selection.regexRuleIds.any(
          (id) => !catalog.regexRules.any((rule) => rule.id == id),
        ) ||
        (selection.presetId != null &&
            !catalog.presets.any(
              (preset) => preset.id == selection.presetId,
            ))) {
      throw StateError('会话资源覆盖引用了不可用的资源');
    }
    await model.saveNativeResourceOverrides(token, selection);
    _check(access);
  }

  List<String> _stringIds(Object? value) {
    if (value is! List || value.any((item) => item is! String)) {
      throw const FormatException('资源 ID 列表无效');
    }
    return value.cast<String>();
  }

  /// 返回当前会话有效租约的提示片段快照，供 Prompt 组装读取。
  /// 运行插件导出器并交给系统另存；返回 false 表示用户取消或会话已变化。
  Future<bool> runExporter(NyxExporter exporter) async {
    if (!isCurrent) return false;
    final bytes = await exporter.export();
    if (!isCurrent) return false;
    final result = await saveLocalDocument(
      suggestedName: exporter.fileName,
      mimeType: exporter.mimeType,
      bytes: Uint8List.fromList(bytes),
    );
    return result == LocalDocumentSaveResult.saved;
  }

  /// 同一注册、运行时与请求只挂载一次；迟到注册、替换或失败后允许重新挂载。
  _ChatNativeCardRuntimeAttachment? _cardRuntimeAttachment;

  /// 按卡片协议或显式 requires 交给卡运行时插件；返回所需但未启用的插件 ID。
  Future<String?> attachCardRuntime(NyxCardRuntimeRequest request) {
    if (!isCurrent) {
      _cardRuntimeAttachment = null;
      return Future.value();
    }
    final resolution = registry.cardRuntimeFor(request);
    final runtime = resolution?.runtime;
    if (runtime == null) {
      _cardRuntimeAttachment = null;
      return Future.value(resolution?.pluginId);
    }
    final registrationToken = resolution?.registrationToken;
    final key = (
      cardId: request.cardId,
      protocol: request.protocol,
      requires: request.requires,
    );
    final existing = _cardRuntimeAttachment;
    if (existing != null &&
        identical(existing.runtime, runtime) &&
        identical(existing.registrationToken, registrationToken) &&
        existing.request == key) {
      return existing.result.future;
    }
    final attachment = _ChatNativeCardRuntimeAttachment(
      runtime,
      registrationToken,
      key,
    );
    _cardRuntimeAttachment = attachment;
    unawaited(() async {
      try {
        await runtime.attach(request);
        final current = isCurrent ? registry.cardRuntimeFor(request) : null;
        if (identical(_cardRuntimeAttachment, attachment) &&
            (!identical(current?.runtime, runtime) ||
                !identical(current?.registrationToken, registrationToken))) {
          _cardRuntimeAttachment = null;
        }
        attachment.result.complete(
          current?.runtime == null ? current?.pluginId : null,
        );
      } catch (error, stack) {
        if (identical(_cardRuntimeAttachment, attachment)) {
          _cardRuntimeAttachment = null;
        }
        attachment.result.completeError(error, stack);
      }
    }());
    return attachment.result.future;
  }

  /// 片段依次经过提示词处理器；处理器抛错时沿用上一步结果。
  Future<List<String>> activePromptContributions() async {
    if (!isCurrent) return const [];
    var fragments = promptInjectionLedger.activeLegacy();
    for (final item in registry.promptProcessors.toList(growable: false)) {
      bool registered() => registry.promptProcessors.any(
        (current) =>
            current.pluginId == item.pluginId &&
            identical(current.value, item.value),
      );
      try {
        if (!registered()) continue;
        final processed = await item.value.process(List.of(fragments));
        if (!isCurrent) return const [];
        if (registered()) fragments = List.unmodifiable(processed);
      } on Object {
        if (!isCurrent) return const [];
        continue;
      }
    }
    return isCurrent ? fragments : const [];
  }

  void consumeEphemeralPrompts(List<NyxPromptInjection> used) {
    if (!isCurrent) return;
    if (promptInjectionLedger.consumeEphemeral(used)) {
      model.invalidateNativePluginInputs();
    }
  }

  /// 变量已写入会话基础值；保留回调契约，不再叠加旧快照覆盖 MVU 投影。
  Map<String, Object?> activeVariables() => const {};

  @override
  Future<String?> readPrompt(NyxPluginAccess access, String key) async {
    _check(access);
    VariableValues.checkKey(key);
    return promptInjectionLedger.readLegacy(access, key);
  }

  @override
  Future<void> setPrompt(
    NyxPluginAccess access,
    String key,
    String? text,
  ) async {
    _require(access, 'prompt.write');
    VariableValues.checkKey(key);
    if (promptInjectionLedger.setLegacy(access, key, text)) {
      _observePromptLease(access);
      model.invalidateNativePluginInputs();
    }
  }

  @override
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) async {
    _check(access);
    final client = http.Client();
    final revoked = access.revoked.then((_) => client.close());
    try {
      final response =
          await (request.method == NyxPluginHttpMethod.post
                  ? client.post(request.uri, body: request.body)
                  : client.get(request.uri))
              .timeout(const Duration(seconds: 30));
      _check(access);
      final bytes = response.bodyBytes;
      if (bytes.length > _networkBodyLimit) {
        throw StateError('插件网络响应超过 ${_networkBodyLimit ~/ 1024} KB');
      }
      return NyxPluginNetworkResponse(
        statusCode: response.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
      );
    } finally {
      client.close();
      unawaited(revoked);
    }
  }

  static const _networkBodyLimit = 2 * 1024 * 1024;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    model.removeListener(_onChatChanged);
    final hadInputs = promptInjectionLedger.clear();
    _promptLeases.clear();
    if (hadInputs) model.invalidateNativePluginInputs();
    registry.dispose();
    _scriptRegistrations.clear();
    _scriptCurrents.clear();
    _scriptOwners.clear();
    _scriptAssets.clear();
    _scriptContexts.clear();
    _cardRuntimeAttachment = null;
    if (_cardPluginConfigs case final binding?) {
      NativeCardPluginConfigs.instance.unbind(sessionId, binding);
      _cardPluginConfigs = null;
    }
    _generationLease?.dispose(cancel: true);
    for (final close in _closeRoutes.toList()) {
      close();
    }
    _closeRoutes.clear();
    unawaited(_tableChanges?.cancel());
    eventBus.dispose();
  }
}

final class _ChatNativeCardRuntimeAttachment {
  _ChatNativeCardRuntimeAttachment(
    this.runtime,
    this.registrationToken,
    this.request,
  );

  final NyxCardRuntime runtime;
  final Object? registrationToken;
  final ({String cardId, String protocol, String? requires}) request;
  final result = Completer<String?>();
}

final class _ChatNativeGenerationLease {
  _ChatNativeGenerationLease({
    required this.token,
    required this.revision,
    required this.current,
    required this.release,
  });

  final ChatSessionSettingsToken token;
  final int revision;
  final bool Function() current;
  final VoidCallback release;
  final _cancelled = Completer<void>();
  PluginGenerationAuthorization? authorization;
  void Function()? cancelOperation;
  bool started = false;
  bool _disposed = false;

  Future<void> get cancelled => _cancelled.future;
  bool get isCurrent => !_disposed && !_cancelled.isCompleted && current();

  void check() {
    if (!isCurrent) dispose(cancel: true);
  }

  void requireCurrent() {
    if (!isCurrent) {
      throw const PluginGenerationPolicyException(
        PluginGenerationPolicyIssue.stale,
      );
    }
  }

  void observe(Future<void> signal) {
    unawaited(signal.then((_) => dispose(cancel: true)));
  }

  void dispose({bool cancel = false}) {
    if (_disposed) return;
    _disposed = true;
    authorization?.close();
    if (!_cancelled.isCompleted) _cancelled.complete();
    if (cancel) cancelOperation?.call();
    release();
  }
}

class _ChatTableDraftReview extends StatefulWidget {
  const _ChatTableDraftReview({
    required this.snapshot,
    required this.draft,
    required this.submit,
  });
  final TableDocument snapshot;
  final TableExtractionDraft draft;
  final Future<TableDocument> Function() submit;

  @override
  State<_ChatTableDraftReview> createState() => _ChatTableDraftReviewState();
}

class _ChatTableDraftReviewState extends State<_ChatTableDraftReview> {
  bool _submitting = false;
  String? _error;

  Future<void> _approve() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final saved = await widget.submit();
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error is TableRepositoryException
            ? error.message
            : '无法提交草稿，请取消后重新提取';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final names = {
      for (final column in snapshot.schema.columns) column.id: column.name,
    };
    final previous = {for (final row in snapshot.rows) row.rowId: row.cells};
    final steps =
        <
          ({
            TableBatchOp operation,
            Map<String, Object?>? before,
            Map<String, Object?> after,
          })
        >[];
    for (final op in widget.draft.operations) {
      final before = previous[op.rowId];
      final after = switch (op.kind) {
        TableBatchOpKind.insertRow => snapshot.schema.prepareCells(
          op.cells,
          useDefaults: true,
        ),
        TableBatchOpKind.updateCell || TableBatchOpKind.updateRow =>
          <String, Object?>{...?before, ...op.cells},
        TableBatchOpKind.deleteRow => const <String, Object?>{},
      };
      steps.add((operation: op, before: before, after: after));
      if (op.kind == TableBatchOpKind.deleteRow) {
        previous.remove(op.rowId);
      } else {
        previous[op.rowId!] = after;
      }
    }
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        title: Text('审阅提取 · ${snapshot.schema.name}'),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.draft.operations.length} 项变更 · 修订 ${widget.draft.expectedRevision}',
              ),
              if (widget.draft.sourceMessageId case final source?)
                Text('来源：$source · 候选 ${widget.draft.sourceSwipeIndex ?? 0}'),
              for (final (index, step) in steps.indexed) ...[
                const SizedBox(height: 12),
                Text(
                  '${index + 1}. ${switch (step.operation.kind) {
                    TableBatchOpKind.insertRow => '新增行',
                    TableBatchOpKind.updateCell => '修改单元格',
                    TableBatchOpKind.updateRow => '修改行',
                    TableBatchOpKind.deleteRow => '删除行',
                  }} · ${step.operation.rowId}',
                ),
                if (step.operation.kind == TableBatchOpKind.deleteRow)
                  for (final cell
                      in (step.before ?? const <String, Object?>{}).entries)
                    Text('${names[cell.key] ?? cell.key}：${cell.value ?? '空'}'),
                for (final cell in step.after.entries)
                  Text(
                    '${names[cell.key] ?? cell.key}：'
                    '${step.before != null ? '${step.before?[cell.key] ?? '空'} → ' : ''}'
                    '${cell.value ?? '空'}',
                  ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(error),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _submitting ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _submitting ? null : _approve,
            child: Text(_submitting ? '提交中…' : '批准并提交'),
          ),
        ],
      ),
    );
  }
}
