// 管理真实聊天会话的原生插件租约、变量持久化、提示片段、槽位与表格审阅。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/plugins/domain/services/sample_table_tracker_plugin.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/variables/variable_values.dart';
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

/// 默认仅自动注册表格跟踪；includeBuiltinCatalog 为当前会话接入全部内置插件。
/// includeTableTracker 仍控制是否自动注册表格，显式 plugins 不受此开关影响。
final class ChatNativePluginHost
    implements
        NyxPluginHostPorts,
        NyxPluginTableReviewPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginExtendedChatPorts,
        NyxPluginPromptPorts,
        NyxPluginRawGenerationPorts,
        NyxPluginResourcePorts {
  ChatNativePluginHost({
    required this.model,
    required this.sessionId,
    required PluginSessionStateRepository states,
    required this._tables,
    required this._context,
    required this._isCurrent,
    this.packages,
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
      startPlugin: (release, host) =>
          _registrations[release.manifest.id]!.start(release, host),
    );
    _accepted = model.acceptedTurnSerial;
    _completed = model.completedReplySerial;
    model.addListener(_onChatChanged);
  }

  static final tableTrackerRelease = NyxPluginRelease(
    manifest: SampleTableTrackerPlugin.manifest(),
    digest: sha256
        .convert(utf8.encode('nyx:sample-table-tracker:1.0.0'))
        .toString(),
    grantedPermissions:
        SampleTableTrackerPlugin.manifest().contributions.permissions,
  );

  /// 一键接入可信目录；显式传给 plugins 时设置 includeTableTracker: false，
  /// 并保留 includeBuiltinCatalog: false，以避免重复 ID。
  /// 保留表格插件原有 release 身份，目录入口仍校验完整发布标识。
  static List<ChatNativePluginRegistration> builtinRegistrations({
    BuiltinNativePluginCatalog? catalog,
  }) {
    final builtins = catalog ?? BuiltinNativePluginCatalog();
    return List.unmodifiable([
      for (final entry in builtins.entries)
        ChatNativePluginRegistration(
          release: entry.id == SampleTableTrackerPlugin.id
              ? tableTrackerRelease
              : entry.release,
          start: builtins.startPlugin,
        ),
    ]);
  }

  static const maxDraftLength = 100000;
  static const maxPromptContributions = 128;
  static const maxPromptBytes = 256 * 1024;

  final ChatViewModel model;
  final String sessionId;
  final PluginPackageRepository? packages;
  final List<ChatNativePluginRegistration> plugins;
  final TableRepository Function() _tables;
  final BuildContext Function() _context;
  final bool Function() _isCurrent;
  final Object? _session;
  final eventBus = NyxEventBus();
  late final NyxPluginRuntimeRegistry registry;
  final _registrations = <String, ChatNativePluginRegistration>{};
  final _closeRoutes = <void Function()>{};
  Map<String, Object?> _pluginVariables = const {};
  final _promptContributions =
      <NyxPluginAccess, Map<String, NyxPromptInjection>>{};
  final _legacyPromptContributions = <NyxPluginAccess, Map<String, String>>{};
  StreamSubscription<TableChangeEvent>? _tableChanges;
  TableRepository? _repository;
  Future<void>? _starting;
  bool _disposed = false;
  bool _reviewing = false;
  int _accepted = 0;
  int _completed = 0;

  bool get isCurrent =>
      !_disposed &&
      _isCurrent() &&
      identical(model.currentSession, _session) &&
      model.sessionId == sessionId &&
      model.captureSettings() != null;

  /// 页面在确有会话与状态仓库时才调用；不会为展示用聊天创建存储或计时器。
  Future<void> start() => _starting ??= Future<void>.microtask(() async {
    if (!isCurrent) return;
    await registry.reconcile(_registrations.values.map((item) => item.release));
  });

  void _check(NyxPluginAccess access) {
    final registration = _registrations[access.pluginId];
    if (!isCurrent ||
        !access.isCurrent ||
        access.sessionId != sessionId ||
        registration?.release.digest != access.digest) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  void _require(NyxPluginAccess access, String permission) {
    _check(access);
    if (!_registrations[access.pluginId]!.release.grantedPermissions.contains(
      permission,
    )) {
      throw StateError('插件未获授权：$permission');
    }
  }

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

  void _onChatChanged() {
    if (!identical(model.currentSession, _session) ||
        model.sessionId != sessionId) {
      dispose();
      return;
    }
    if (!isCurrent) return;
    final accepted = model.acceptedTurnSerial;
    final acceptedId = model.acceptedTurnId;
    final completed = model.completedReplySerial;
    final completedId = model.completedReplyTurnId;
    if (accepted != _accepted) {
      _accepted = accepted;
      eventBus.publish('chat.message.accepted', sessionId, {
        'serial': accepted,
        if (acceptedId != null) 'turnId': acceptedId,
      });
    }
    if (completed != _completed) {
      _completed = completed;
      eventBus.publish('chat.reply.completed', sessionId, {
        'serial': completed,
        if (completedId != null) 'turnId': completedId,
      });
    }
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
    final repository = _repositoryFor(access);
    await _present<void>(
      access,
      MaterialPageRoute<void>(
        builder: (_) =>
            TablesPage(repository: repository, sessionId: sessionId),
      ),
    );
  }

  @override
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) async {
    _check(access);
    if (draft.sessionId != sessionId) throw StateError('表格草稿不属于当前会话');
    if (_reviewing) throw StateError('请先完成当前表格审阅');
    _reviewing = true;
    try {
      // 固定行 ID，并由草稿构造器将来源信息写入新增行，保持预览与提交一致。
      draft = TableExtractionDraft(
        id: draft.id,
        sessionId: draft.sessionId,
        tableId: draft.tableId,
        expectedRevision: draft.expectedRevision,
        sourceMessageId: draft.sourceMessageId,
        sourceSwipeIndex: draft.sourceSwipeIndex,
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
      final snapshot = await tableSnapshot(access, draft.tableId);
      if (snapshot == null) throw StateError('目标表不存在');
      const TableExtractionService().preview(snapshot, draft);
      _check(access);
      return await _present<TableDocument>(
        access,
        DialogRoute<TableDocument>(
          context: _context(),
          barrierDismissible: false,
          builder: (_) => _ChatTableDraftReview(
            snapshot: snapshot,
            draft: draft,
            submit: () {
              _check(access);
              return _repositoryFor(access).applyBatch(
                sessionId,
                draft.tableId,
                draft.operations,
                expectedRevision: draft.expectedRevision,
              );
            },
          ),
        ),
      );
    } finally {
      _reviewing = false;
    }
  }

  Future<T?> _present<T>(NyxPluginAccess access, Route<T> route) async {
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
    unawaited(
      access.revoked.then((_) {
        if (!finished) close();
      }),
    );
    try {
      final result = await navigator.push(route);
      _check(access);
      return result;
    } finally {
      finished = true;
      _closeRoutes.remove(close);
    }
  }

  @override
  Future<String?> generate(NyxPluginAccess access, String prompt) async {
    _check(access);
    final token = model.captureSettings()!;
    final revision = model.currentSession!.revision;
    final approved = await _present<bool>(
      access,
      DialogRoute<bool>(
        context: _context(),
        builder: (context) => AlertDialog(
          title: const Text('允许本次生成？'),
          content: SingleChildScrollView(child: Text('仅发送以下提示词：\n\n$prompt')),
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
    );
    _check(access);
    if (approved != true ||
        !model.isSettingsCurrent(token) ||
        model.currentSession!.revision != revision) {
      return null;
    }
    bool current() => isCurrent && access.isCurrent;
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
    final operation = builtin
        ? model.startBuiltinTableGeneration(
            token: token,
            expectedRevision: revision,
            input: prompt,
            isRendererCurrent: current,
          )
        : grant == null
        ? null
        : model.startPluginGeneration(
            token: token,
            grant: grant,
            expectedRevision: revision,
            input: prompt,
            rawMessages: [
              ChatMessage(role: ChatMessageRole.user, content: prompt),
            ],
            isRendererCurrent: current,
          );
    if (operation == null) throw StateError('当前会话暂时无法生成');
    bool finished = false;
    unawaited(
      access.revoked.then((_) {
        if (!finished) operation.cancel();
      }),
    );
    try {
      final result = await operation.result;
      _check(access);
      return result;
    } finally {
      finished = true;
    }
  }

  @override
  Future<List<int>> readAsset(
    NyxPluginAccess access,
    String relativePath,
  ) async {
    _check(access);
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

  Never _unsupported(NyxPluginAccess access, String capability) {
    _check(access);
    throw UnsupportedError('当前聊天宿主尚未接入$capability');
  }

  @override
  Future<Object?> readVariable(NyxPluginAccess access, String key) async {
    _check(access);
    VariableValues.checkKey(key);
    // 显式 null 也是插件写入的值，不能回退到 MVU 投影中的旧值。
    final projected = model.currentSession!.projectedChatVariables();
    return _pluginVariables.containsKey(key)
        ? _pluginVariables[key]
        : projected[key];
  }

  @override
  Future<void> writeVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) async {
    _check(access);
    VariableValues.checkKey(key);
    if (!model.canManageSession(sessionId)) {
      throw StateError('当前会话暂时无法修改变量');
    }
    final session = model.currentSession!;
    final stream = session.messageStream;
    // 仅合并写入键，不能把完整投影写回基础变量后再次重放 MVU。
    final variables = VariableValues({...stream.chatVariables, key: value})
        .entries;
    final pluginVariables = VariableValues({
      ..._pluginVariables,
      key: variables[key],
    }).entries;
    final next = stream.copyWith(
      chatMetadata: {...stream.chatMetadata, 'variables': variables},
    );
    _check(access);
    session.replaceMessageStream(next);
    _pluginVariables = pluginVariables;
    model.invalidateNativePluginInputs();
    session.changed(DateTime.now().toUtc());
    final saved = await model.retrySave(sessionId);
    _check(access);
    if (!saved) throw StateError('无法保存会话变量，请重试保存');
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
        if (!session.character.isLibraryManaged) {
          return Map.unmodifiable(stream.characterVariables);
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
    if (!model.canManageSession(sessionId)) {
      throw StateError('当前会话暂时无法修改变量');
    }
    final session = model.currentSession!;
    final stream = session.messageStream;
    final safe = VariableValues(values).entries;
    switch (scope) {
      case NyxVariableScope.global:
      case NyxVariableScope.character:
        if (scope == NyxVariableScope.character &&
            !session.character.isLibraryManaged) {
          session.replaceMessageStream(
            stream.copyWith(characterVariables: safe),
          );
          break;
        }
        await model.replaceSharedPluginVariableScope(
          sessionId,
          scope,
          safe,
          isCurrent: () => isCurrent && access.isCurrent,
          revoked: access.revoked,
        );
        _check(access);
        return;
      case NyxVariableScope.chat:
        final next = stream.copyWith(
          chatMetadata: {...stream.chatMetadata, 'variables': safe},
        );
        _check(access);
        session.replaceMessageStream(next);
        // 旧入口的临时值不能覆盖新作用域写入或让删除的键复活。
        _pluginVariables = const {};
        model.invalidateNativePluginInputs();
        break;
      case NyxVariableScope.message:
      case NyxVariableScope.swipe:
        final target = _boundPluginMessage(stream);
        if (target == null) throw StateError('当前会话没有可绑定的消息或 swipe');
        await model.replaceNativeMessageVariables(
          sessionId,
          target.id,
          safe,
          isCurrent: () => isCurrent && access.isCurrent,
        );
        _check(access);
        return;
    }
    _check(access);
    session.changed(DateTime.now().toUtc());
    if (!await model.retrySave(sessionId)) throw StateError('无法保存会话变量，请重试保存');
    _check(access);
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
    _checkPromptBudget(
      access,
      injection.key,
      injection.content,
      structured: true,
    );
    final values = _promptContributions.putIfAbsent(access, () {
      unawaited(
        access.revoked.then((_) {
          final removed = _promptContributions.remove(access);
          if ((removed?.isNotEmpty ?? false) && isCurrent) {
            model.invalidateNativePluginInputs();
          }
        }),
      );
      return {};
    });
    // 保存本次注册的独立对象，避免消费同值的后续注册或其他插件的条目。
    values[injection.key] = NyxPromptInjection(
      key: injection.key,
      content: injection.content,
      role: injection.role,
      position: injection.position,
      depth: injection.depth,
      order: injection.order,
      ephemeral: injection.ephemeral,
    );
    model.invalidateNativePluginInputs();
  }

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) async {
    _require(access, 'prompt.write');
    if (_promptContributions[access]?.remove(key) != null) {
      model.invalidateNativePluginInputs();
    }
  }

  List<NyxPromptInjection> activePromptInjections({
    bool includeEphemeral = true,
  }) => isCurrent
      ? List.unmodifiable([
          for (final entry in _promptContributions.entries)
            if (entry.key.isCurrent)
              for (final injection in entry.value.values)
                if (includeEphemeral || !injection.ephemeral) injection,
        ])
      : const [];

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

  Future<bool> _confirmRawGeneration(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    final preview = [
      if (request.systemPrompt != null && request.systemPrompt!.trim().isNotEmpty)
        '系统：\n${request.systemPrompt!.trim()}',
      for (final message in request.messages)
        '${message.role}：\n${message.text}',
    ].join('\n\n');
    final approved = await _present<bool>(
      access,
      DialogRoute<bool>(
        context: _context(),
        builder: (context) => AlertDialog(
          title: const Text('允许本次原生生成？'),
          content: SingleChildScrollView(
            child: Text('仅发送以下内容：\n\n$preview'),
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
    return _streamRawAfterApproval(access, request);
  }

  Stream<String> _streamRawAfterApproval(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async* {
    final approved = await _confirmRawGeneration(access, request);
    if (!approved) return;
    yield* model.streamNativeRaw(
      sessionId,
      request,
      isCurrent: () => isCurrent && access.isCurrent,
      revoked: access.revoked,
    );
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
  List<String> activePromptContributions() {
    if (!isCurrent) return const [];
    return List<String>.unmodifiable([
      for (final entry in _legacyPromptContributions.entries)
        if (entry.key.isCurrent) ...entry.value.values,
    ]);
  }

  void consumeEphemeralPrompts(List<NyxPromptInjection> used) {
    if (!isCurrent) return;
    var changed = false;
    for (final entry in _promptContributions.entries) {
      if (!entry.key.isCurrent) continue;
      for (final injection in used) {
        if (injection.ephemeral &&
            identical(entry.value[injection.key], injection)) {
          entry.value.remove(injection.key);
          changed = true;
        }
      }
    }
    if (changed) model.invalidateNativePluginInputs();
  }

  /// 只读快照保留显式 null；失效宿主不能向其他会话贡献变量。
  Map<String, Object?> activeVariables() =>
      isCurrent ? _pluginVariables : const {};

  @override
  Future<String?> readPrompt(NyxPluginAccess access, String key) async {
    _check(access);
    VariableValues.checkKey(key);
    return _legacyPromptContributions[access]?[key];
  }

  @override
  Future<void> setPrompt(
    NyxPluginAccess access,
    String key,
    String? text,
  ) async {
    _check(access);
    VariableValues.checkKey(key);
    final existing = _legacyPromptContributions[access];
    if (existing?[key] == text) return;
    if (text == null) {
      existing?.remove(key);
      model.invalidateNativePluginInputs();
      return;
    }
    _checkPromptBudget(access, key, text, structured: false);
    if (existing != null) {
      existing[key] = text;
      model.invalidateNativePluginInputs();
      return;
    }
    final prompts = <String, String>{key: text};
    _legacyPromptContributions[access] = prompts;
    // 绑定具体租约，旧实例迟到的清理不能移除同一插件的新实例片段。
    unawaited(
      access.revoked.then((_) {
        if (identical(_legacyPromptContributions[access], prompts)) {
          _legacyPromptContributions.remove(access);
          if (prompts.isNotEmpty) model.invalidateNativePluginInputs();
        }
      }),
    );
    model.invalidateNativePluginInputs();
  }

  void _checkPromptBudget(
    NyxPluginAccess access,
    String key,
    String text, {
    required bool structured,
  }) {
    if (text.length > maxPromptBytes) {
      throw const FormatException('插件提示片段超出预算');
    }
    var count = 1;
    var bytes = utf8.encode(key).length + utf8.encode(text).length;
    for (final entry in _legacyPromptContributions.entries) {
      if (!entry.key.isCurrent) continue;
      for (final prompt in entry.value.entries) {
        if (!structured && identical(entry.key, access) && prompt.key == key) {
          continue;
        }
        count++;
        bytes +=
            utf8.encode(prompt.key).length + utf8.encode(prompt.value).length;
      }
    }
    for (final entry in _promptContributions.entries) {
      if (!entry.key.isCurrent) continue;
      for (final prompt in entry.value.values) {
        if (structured && identical(entry.key, access) && prompt.key == key) {
          continue;
        }
        count++;
        bytes +=
            utf8.encode(prompt.key).length + utf8.encode(prompt.content).length;
      }
    }
    if (count > maxPromptContributions || bytes > maxPromptBytes) {
      throw const FormatException('插件提示片段超出预算');
    }
  }

  @override
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) async => _unsupported(access, '插件网络请求');

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    model.removeListener(_onChatChanged);
    final hadInputs =
        _pluginVariables.isNotEmpty ||
        _promptContributions.values.any((prompts) => prompts.isNotEmpty) ||
        _legacyPromptContributions.values.any((prompts) => prompts.isNotEmpty);
    _pluginVariables = const {};
    _promptContributions.clear();
    _legacyPromptContributions.clear();
    if (hadInputs) model.invalidateNativePluginInputs();
    registry.dispose();
    for (final close in _closeRoutes.toList()) {
      close();
    }
    _closeRoutes.clear();
    unawaited(_tableChanges?.cancel());
    eventBus.dispose();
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
