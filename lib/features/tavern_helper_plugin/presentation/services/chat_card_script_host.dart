// 将获准的角色卡脚本连接到当前会话，按真实消息候选归属校验并持久化有界写入。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_document_transfer.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_document_downloads.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/st_chat_stream_mapper.dart';
import 'package:nyx/features/stories/data/services/st_chat_snapshot_adapter.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_character_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';

import 'package:crypto/crypto.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/core/platform/compatibility/compatibility_method_catalog.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxPromptInjection, NyxPromptPosition;
import 'package:nyx/features/plugins/domain/services/plugin_interaction_service.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_host_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_rpc_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_lorebook_settings.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/message_api_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_json.dart';

import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_candidate_identity.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_card_structural_plan.dart';
import 'package:nyx/features/stories/domain/services/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api_patch.dart';
import 'package:nyx/features/stories/domain/services/session_variable_writer.dart';
import 'package:nyx/features/stories/domain/models/variable_address.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_settings_token.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_host.dart';
import 'package:nyx/features/stories/data/services/chat_card_event_adapter.dart';
import 'package:nyx/features/stories/data/services/chat_card_event_hub.dart'
    show ChatCardEventError, ChatCardEventException, ChatCardEventReport;
import 'package:nyx/features/stories/data/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/data/services/chat_card_slash_commands.dart';

import 'chat_card_worldbook_patch.dart';
import 'chat_card_worldbook_reader.dart';

part 'chat_card_script_buttons.dart';
part 'chat_card_script_composer.dart';
part 'chat_card_script_documents.dart';
part 'chat_card_script_generation.dart';
part 'chat_card_script_interactions.dart';
part 'chat_card_script_session_settings.dart';
part 'chat_card_script_messages.dart';
part 'chat_card_script_slash.dart';
part 'chat_card_script_variables.dart';
part 'chat_card_script_worldbook_settings.dart';
part 'chat_card_script_worldbook_management.dart';

/// Atomic stable-message variable CAS owner callback. The default host
/// implementation uses the current ChatCardSessionHost guarded stream owner.
typedef ChatCardMessageVariableWriter = Future<int?> Function(
  String sessionId,
  String messageId,
  int swipeId, {
  required int expectedRevision,
  required String opId,
  required Map<String, Object?> values,
  required bool Function() isCurrent,
  required Future<void> revoked,
});

/// Supplied by the application from the native request lease, never decoded
/// from [ChatCardScriptHost.dispatchTrusted]'s script parameters. [isCurrent]
/// must become false synchronously when the lease ends. [revoked] also wakes
/// work suspended in approval, planning, persistence or transport.
final class ChatCardScriptRequestContext implements TavernNativeRequestContext {
  const ChatCardScriptRequestContext({
    required this._messageIndex,
    required this._documentId,
    required this._isCurrent,
    required this._deadline,
    required this._revoked,
  }) : _nativeLease = null;

  /// Preserve the actual native authority for the approved generation route.
  ChatCardScriptRequestContext.fromLease({
    required int messageIndex,
    required CompatibilityScriptLease lease,
  }) : this._(
         messageIndex: messageIndex,
         documentId: lease.identity.documentLeaseId,
         isCurrent: lease.isCurrent,
         deadline: DateTime.now().add(lease.remainingTime),
         revoked: lease.ended.then<void>((_) {}),
         nativeLease: lease,
       );

  const ChatCardScriptRequestContext._({
    required this._messageIndex,
    required this._documentId,
    required this._isCurrent,
    required this._deadline,
    required this._revoked,
    required this._nativeLease,
  });

  @override
  int get messageIndex => _messageIndex;
  @override
  String get documentId => _documentId;
  @override
  bool Function() get isCurrent => _isCurrent;
  @override
  DateTime get deadline => _deadline;
  @override
  Future<void> get revoked => _revoked;
  @override
  CompatibilityScriptLease? get nativeLease => _nativeLease;

  final int _messageIndex;
  final String _documentId;
  final bool Function() _isCurrent;
  final DateTime _deadline;
  final Future<void> _revoked;
  final CompatibilityScriptLease? _nativeLease;
}

/// Exact immutable draft shown by trusted UI before a structural message write.
final class ChatCardStructuralRequestProposal {
  ChatCardStructuralRequestProposal._({
    required this.method,
    required this.expectedRevision,
    required List<String> affectedMessageIds,
    required List<String> beforeMessageIds,
    required List<String> afterMessageIds,
    required List<ChatCardStructuralMessageSummary> newMessages,
  }) : affectedMessageIds = List.unmodifiable(affectedMessageIds),
       beforeMessageIds = List.unmodifiable(beforeMessageIds),
       afterMessageIds = List.unmodifiable(afterMessageIds),
       newMessages = List.unmodifiable(newMessages);

  final String method;
  final int expectedRevision;
  final List<String> affectedMessageIds;
  final List<String> beforeMessageIds;
  final List<String> afterMessageIds;
  final List<ChatCardStructuralMessageSummary> newMessages;
}

final class ChatCardStructuralMessageSummary {
  const ChatCardStructuralMessageSummary({
    required this.role,
    required this.name,
    required this.hidden,
    required this.text,
    required this.swipeCount,
  });
  final String role;
  final String name;
  final bool hidden;
  final String text;
  final int swipeCount;
}

/// This host is tied to one activation, not merely a reusable session ID. The
/// caller supplies native document identity and a renderer lease; neither may
/// originate in the JavaScript request payload. No plugin grants are issued.
///
/// Supported chat.set fields: message_id, message, name, unchanged role,
/// is_hidden, swipe_id, and same-length swipes (candidate identity is positional).
/// 获得原生租约与消息变量写授权的调用可原子替换各既有候选的 data/swipes_data。
/// 旧本地入口仍只写来源候选；extra/swipes_info 始终保留原归属限制。
/// Source IDs, dates, envelope metadata and turn links remain document-owned.
/// Linked reply text changes require the owner to retain generation metadata;
/// otherwise they are rejected. Edited text loses its old MVU authorization.
///
/// Structural mutations require a separate trusted owner. The record-update
/// path cannot resize candidates or change stream order/length. Normalized
/// candidate maps cannot truthfully supply public-extra provenance.
final class ChatCardScriptHost implements TavernNativeHostBridge {
  ChatCardScriptHost({
    required this.chat,
    this.characters,
    this.interactionService,
    this.onSystemUiChanged,
    required this._isCurrent,
    required this._isAuthorized,
    this.onGenerationRequest,
    this._generationCoordinator,
    this._enableStructuralWrites = false,
    this.confirmStructural,
    this.readScopedVariables,
    this.writeScopedVariables,
    ChatCardMessageVariableWriter? writeMessageVariables,
    this.confirmWorldbookReplace,
    this.onResourcesChanged,
    this.storageRepository,
    this.eventTransport,
    this.eventEpoch,
    this.prepareTimeout = const Duration(seconds: 5),
  }) : _injectedWriteMessageVariables = writeMessageVariables,
       _session = chat.currentSession,
       _token = chat.captureSettings();

  final ChatCardSessionHost chat;
  final CharacterRepository? characters;
  final PluginInteractionService? interactionService;
  final _interactionLifetime = Completer<void>();
  final _interactionOwners = <String, Object>{};
  final void Function(bool)? onSystemUiChanged;
  final _documentTransfer = TavernDocumentTransfer();
  late final _documentDownloads = TavernDocumentDownloads(
    onSystemUiChanged: onSystemUiChanged,
  );
  final bool Function() _isCurrent;
  final bool Function() _isAuthorized;
  final ChatSession? _session;
  final ChatSessionSettingsToken? _token;
  final CardStorageRepository? storageRepository;
  final ChatCardEventTransport? eventTransport;
  final int? eventEpoch;
  final Duration prepareTimeout;

  /// 延迟到首次使用时创建，以便把已保存按钮的事件名交给适配器作为可信宿主事件。
  late final ChatCardEventAdapter? _eventAdapter = _createEventAdapter(
    eventTransport,
    eventEpoch ?? chat.captureSettings()?.epoch,
    chat.currentSession?.id,
    _isCurrent,
    isSavedButtonEvent: _isSavedButtonEvent,
  );
  final ChatCardWorldbookConfirm? confirmWorldbookReplace;
  final ChatCardMessageVariableWriter? _injectedWriteMessageVariables;
  final _sessionVariableWriter = const SessionVariableWriter();

  final _eventDocuments = <String, ChatCardEventDocumentIdentity>{};

  static ChatCardEventAdapter? _createEventAdapter(
    ChatCardEventTransport? transport,
    int? epoch,
    String? sessionId,
    bool Function() isCurrent, {
    bool Function(String event)? isSavedButtonEvent,
  }) {
    if (transport == null || epoch == null || sessionId == null) return null;
    return ChatCardEventAdapter(
      sessionId: sessionId,
      epoch: epoch,
      isCurrent: isCurrent,
      deliver: transport,
      // 仅当前会话保存的按钮事件可以经可信入口广播。
      customHostEvent: isSavedButtonEvent,
    );
  }

  static int _nextStorageEpoch = 0;
  final int _storageEpoch = ++_nextStorageEpoch;
  Map<String, String> _localStorage = const {};
  Future<void>? _storagePreparation;
  Future<void>? _variablePreparation;
  final _sharedVariableSnapshots = <String, Map<String, Object?>>{};
  Future<void> _storageWrites = Future<void>.value();
  int _storageRevision = 0;
  bool _storageReady = false;
  bool _storageNeedsReset = true;

  /// Reserved for future approved UI wiring; never invoked by this host.
  final Future<Object?> Function(String method, Map<String, Object?> params)?
  onGenerationRequest;

  /// Owned by this activation; [dispose] closes pending approvals and jobs.
  final ChatCardGenerationHost? _generationCoordinator;
  TavernNativeRpcAdapter? _nativeHostInstance;
  TavernNativeRpcAdapter get _nativeHost =>
      _nativeHostInstance ??= TavernNativeRpcAdapter(host: this);

  /// Availability only; every call still checks the session, source and lease.
  Map<String, Object> get nativeCapabilities => Map.unmodifiable({
    'state.persist': true,
    'ui.popup': interactionService != null,
    'ui.notice': interactionService != null,
    'ui.notice.clear': interactionService != null,
    'chat.messages.get': 'partial',
    'chat.draft.get': true,
    'chat.draft.set': true,
    'chat.messages.set': 'partial',
    'chat.messages.create': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'chat.messages.delete': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'chat.messages.rotate': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'vars.get': 'partial',
    'vars.replace': 'partial',
    for (final scope in [
      'global',
      'character',
      'preset',
      'chat',
      'message',
      'script',
      'extension',
    ])
      'vars.read.$scope': switch (scope) {
        'global' => readScopedVariables != null ? 'partial' : false,
        'character' => _hasActiveVariableScope('character') ? 'partial' : false,
        'chat' => true,
        'message' => true,
        // Stored in the chat's own opaque metadata: real and durable, but the
        // table is chat- or frame-scoped rather than a global script registry.
        'preset' || 'script' || 'extension' => 'partial',
        _ => false,
      },
    for (final scope in [
      'global',
      'character',
      'preset',
      'chat',
      'message',
      'script',
      'extension',
    ])
      'vars.write.$scope': switch (scope) {
        'global' ||
        'character' => writeScopedVariables != null ? 'partial' : false,
        'chat' => true,
        'message' => writeMessageVariables != null,
        'preset' || 'script' || 'extension' => 'partial',
        _ => false,
      },
    'events.emit': _eventAdapter != null ? 'partial' : false,
    for (final method in ChatCardEventAdapter.methods)
      method: _eventAdapter != null ? 'partial' : false,
    // 注入只登记在本轮会话内存中，撤销或禁用即清空，不产生跨会话残留。
    'prompt.inject': true,
    // 按钮表按脚本归属保存在会话元数据里，写入仍经过会话 CAS 与权限检查。
    'script.buttons.set': true,
    'generation.start': _generationCoordinator != null ? 'partial' : false,
    'generation.raw': _generationCoordinator != null ? 'partial' : false,
    'generation.cancel': _generationCoordinator != null,
    // The executor is created per request inside this host, so every slash
    // command reaches the same session, structural and generation owners.
    'commands.execute': 'partial',
    'character.get': 'partial',
    'persona.get': chat.currentSession?.persona != null ? 'partial' : false,
    'preset.get': chat.resources != null ? 'partial' : false,
    'session.resources': true,
    'resource.document': _token != null ? 'partial' : false,
    'settings.session.sampling': 'partial',
    for (final name in ['get', 'entries', 'character'])
      'resource.worldbook.$name': chat.resources != null ? 'partial' : false,
    'resource.worldbook.document': chat.resources != null ? 'partial' : false,
    'resource.worldbook.settings': 'partial',
    'resource.worldbook.settings.set': 'partial',
    // Field writes require the existing explicit write grant and confirmation;
    // transport staging adds no global resource permission.
    'resource.worldbook.replace':
        chat.resources != null &&
            _token != null &&
            confirmWorldbookReplace != null
        ? 'partial'
        : false,
    'resource.worldbook.globalNames': chat.resources != null
        ? 'partial'
        : false,
    'resource.worldbook.names':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    'resource.worldbook.characterNames':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    'resource.worldbook.chatName':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    for (final name in ['set', 'remove', 'clear', 'reset'])
      'storage.entries.$name': storageRepository != null,
  });

  static final _nativeMethods = CompatibilityMethodCatalog.hostMethods;

  @override
  Set<String> get supportedNativeMethods {
    if (!_current()) return const {};
    return CompatibilityMethodCatalog.supportedNativeMethods(
      nativeCapabilities,
    );
  }

  Future<Object?> dispatchNativeTrusted(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) async {
    if (!_current(request.isCurrent) ||
        !DateTime.now().isBefore(request.deadline)) {
      throw StateError('unavailable');
    }
    try {
      return await _nativeHost.dispatch(method, params, request: request);
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  @override
  Future<Object?> dispatchNative(
    String method,
    Map<String, Object?> params, {
    required TavernNativeRequestContext request,
    required TavernWriteLease lease,
  }) {
    lease.check();
    if (!supportedNativeMethods.contains(method)) {
      throw StateError('unavailable');
    }
    final call = _operationCall(method, params);
    final scoped = ChatCardScriptRequestContext._(
      messageIndex: request.messageIndex,
      documentId: request.documentId,
      isCurrent: () => lease.isCurrent && request.isCurrent(),
      deadline: request.deadline,
      revoked: request.revoked,
      nativeLease: request.nativeLease,
    );
    return _dispatchWithLease(call.$1, call.$2, request: scoped);
  }

  static (String, Map<String, Object?>) _operationCall(
    String method,
    Map<String, Object?> params,
  ) {
    final operation = CompatibilityMethodCatalog.hostOperations[method];
    if (operation == null) throw StateError('unavailable');
    final input = Map<String, Object?>.of(params);
    final key = operation == 'chat.set'
        ? 'patches'
        : operation == 'chat.create'
        ? 'drafts'
        : null;
    if (key != null) {
      if (!input.containsKey(key) || input.containsKey('messages')) {
        throw StateError('invalid');
      }
      input['messages'] = input.remove(key);
    }
    return (operation, input);
  }

  static (String, Map<String, Object?>) _nativeCall(
    String method,
    Map<String, Object?> params,
  ) {
    final native = _nativeMethods[method];
    if (native == null) return (method, params);
    final input = Map<String, Object?>.of(params);
    final key = method == 'chat.set'
        ? 'patches'
        : method == 'chat.create'
        ? 'drafts'
        : null;
    if (key != null) {
      if (!input.containsKey('messages') || input.containsKey(key)) {
        throw StateError('invalid');
      }
      input[key] = input.remove('messages');
    }
    return (native, input);
  }

  final bool _enableStructuralWrites;
  final FutureOr<bool> Function(
    ChatCardStructuralRequestProposal proposal, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  })?
  confirmStructural;
  final Future<Map<String, Object?>> Function(String scope)?
  readScopedVariables;
  final Future<int?> Function(
    String scope,
    Map<String, Object?> values, {
    required String opId,
    required int expectedRevision,
    required bool Function() isCurrent,
    required Future<void> revoked,
  })?
  writeScopedVariables;
  final _requests = <_CardScriptRequestLease>{};
  final _receipts = <(String, String), ({String digest, int revision})>{};
  bool _writing = false;
  bool _revoked = false;

  final _injectedPrompts = <String, NyxPromptInjection>{};

  final void Function()? onResourcesChanged;
  StreamSubscription<void>? _resourceChanges;
  bool Function()? _worldbookScopeCurrent;
  ChatCardWorldbookReader? _worldbookReader;
  Future<void>? _worldbookPreparation;
  bool _worldbooksInvalidated = false;
  int _worldbookUpdatesInFlight = 0;
  bool _worldbookBindingInFlight = false;
  int _worldbookChangeCount = 0;
  final _approvedCatalogBookIds = <String>{};
  final _worldbookTransactions = <String, _CardWorldbookTransaction>{};
  bool _listeningForSelection = false;

  bool _current([bool Function()? requestCurrent]) {
    final token = _token;
    final active =
        !_revoked &&
        _session != null &&
        token != null &&
        identical(chat.currentSession, _session) &&
        chat.isSettingsCurrent(token) &&
        _isCurrent() &&
        _isAuthorized();
    if (!active) dispose();
    return active && (requestCurrent?.call() ?? true);
  }

  void _check([bool Function()? requestCurrent]) {
    if (!_current(requestCurrent)) throw StateError('unavailable');
  }

  /// Preloads discovery only. A missing catalog, a failed read or a timeout
  /// cannot prevent an otherwise authorized card from loading.
  Future<void> prepareWorldbooks({Duration? timeout}) =>
      _worldbookPreparation ??= _prepareWorldbooks(timeout ?? prepareTimeout);

  Future<void> _prepareWorldbooks(Duration timeout) async {
    if (!_current()) return;
    final session = _session!;
    final repository = chat.resources;
    if (repository == null) return;
    final selection = session.resources;
    bool scopeCurrent() =>
        _current() &&
        !_worldbooksInvalidated &&
        identical(session.resources, selection);
    _worldbookScopeCurrent = scopeCurrent;
    var pending = true;
    try {
      _resourceChanges = repository.changes.listen(
        (_) {
          _worldbookChangeCount++;
          _invalidateWorldbooks();
        },
        onError: (Object _) => _invalidateWorldbooks(force: true),
        onDone: () => _invalidateWorldbooks(force: true),
      );
      chat.addListener(_checkWorldbookSelection);
      _listeningForSelection = true;
      final reader = await ChatCardWorldbookReader.load(
        repository: repository,
        selection: selection,
        isCurrent: scopeCurrent,
        requestCurrent: () => pending,
      ).timeout(timeout);
      if (scopeCurrent()) _worldbookReader = reader;
    } on Object {
      // The detached catalog is optional. Do not publish partial or late data.
    } finally {
      pending = false;
    }
  }

  void _checkWorldbookSelection() {
    if (!_worldbookBindingInFlight && _worldbookScopeCurrent?.call() == false) {
      _invalidateWorldbooks(force: true);
    }
  }

  void _invalidateWorldbooks({bool force = false}) {
    if (!_current() ||
        _worldbooksInvalidated ||
        (!force && _worldbookUpdatesInFlight > 0)) {
      return;
    }
    _worldbooksInvalidated = true;
    for (final transaction in _worldbookTransactions.values.toList()) {
      _closeWorldbookTransaction(transaction);
    }
    _worldbookReader = null;
    onResourcesChanged?.call();
  }

  Future<ChatCardWorldbookReader> _requireWorldbookReader(
    bool Function()? requestCurrent,
  ) async {
    if (requestCurrent == null) throw StateError('unavailable');
    _check(requestCurrent);
    final existing = _worldbookReader;
    if (existing != null &&
        !_worldbooksInvalidated &&
        _worldbookScopeCurrent?.call() == true) {
      return existing;
    }
    if (_worldbookPreparation == null && !_worldbooksInvalidated) {
      throw StateError('unavailable');
    }
    await _worldbookPreparation;
    _check(requestCurrent);
    if (_worldbooksInvalidated) throw StateError('stale');
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      throw StateError('unavailable');
    }
    return reader;
  }

  /// Permanently ends this activation, including catalog observation and reads.
  void dispose() {
    if (_revoked) return;
    _revoked = true;
    _interactionLifetime.complete();
    for (final owner in _interactionOwners.values) {
      unawaited(interactionService?.clearNotices(owner: owner));
    }
    _interactionOwners.clear();
    _nativeHostInstance?.dispose();
    _documentTransfer.close();
    _documentDownloads.close();
    _eventAdapter?.dispose();
    _eventDocuments.clear();
    // 撤销或禁用后不得继续向生成管线提供过期注入。
    _injectedPrompts.clear();
    _generationCoordinator?.close();
    for (final request in _requests) {
      request.revoke();
    }
    for (final transaction in _worldbookTransactions.values.toList()) {
      _closeWorldbookTransaction(transaction);
    }
    _worldbookReader = null;
    _worldbookScopeCurrent = null;
    unawaited(_resourceChanges?.cancel());
    _resourceChanges = null;
    if (_listeningForSelection) {
      _listeningForSelection = false;
      chat.removeListener(_checkWorldbookSelection);
    }
  }

  /// Revoke synchronously, then drain accepted persistence work before its owner
  /// retires the repository. Queued work rechecks revocation before any IO.
  Future<void> close() {
    dispose();
    return _storageWrites;
  }

  Map<String, Object?> _worldbookSnapshot() {
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      return const {
        'status': 'unavailable',
        'names': null,
        'character': null,
        'chat': {'status': 'unavailable', 'name': null},
      };
    }
    Map<String, Object?> chatBinding;
    try {
      chatBinding = {
        'status': 'ready',
        'name': reader.getChatWorldbookName('current'),
      };
    } on TavernFailure {
      chatBinding = const {'status': 'unavailable', 'name': null};
    }
    return {
      'status': 'ready',
      'names': reader.getWorldbookNames(),
      'character': reader.getCharWorldbookNames('current'),
      'chat': chatBinding,
    };
  }

  Future<Object?> _getWorldbookDocument(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    _keys(params, const {'name'});
    final name = params['name'];
    if (name is! String || !ChatCardWorldbookReader.isValidName(name)) {
      throw StateError('invalid');
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    final book = reader.bookForName(name);
    if (book == null) throw StateError('unavailable');
    _check(requestCurrent);
    final source = book.source;
    if (source == null) return null;
    try {
      final root = readWorldbookDocument(source.document);
      final projected = ChatCardWorldbookReader.toSillyTavernDocument(root);
      _check(requestCurrent);
      return projected;
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    } on Object {
      throw StateError('unavailable');
    }
  }

  Future<Object?> _getWorldbookDocumentPage(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    _keys(
      params,
      params.containsKey('revision')
          ? const {'name', 'offset', 'revision'}
          : const {'name', 'offset'},
    );
    final name = params['name'];
    final offset = params['offset'];
    final revision = params['revision'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        offset is! int ||
        offset < 0 ||
        (revision != null &&
            (revision is! String ||
                revision.isEmpty ||
                revision.length > 256))) {
      throw StateError('invalid');
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    try {
      return await reader.getWorldbookDocumentPage(
        name,
        offset: offset,
        revision: revision as String?,
        requestCurrent: requestCurrent,
      );
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  Future<Object?> _getWorldbook(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    final paged = params.containsKey('offset');
    _keys(
      params,
      paged
          ? (params.containsKey('revision')
                ? const {'name', 'offset', 'revision'}
                : const {'name', 'offset'})
          : const {'name'},
    );
    final name = params['name'];
    final offset = params['offset'];
    final revision = params['revision'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        (paged &&
            (offset is! int ||
                offset < 0 ||
                offset > ChatCardWorldbookReader.maxBookEntries)) ||
        (params.containsKey('revision') &&
            (revision is! String || revision.length > 128))) {
      throw StateError('invalid');
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    try {
      final Object entries = paged
          ? await reader.getWorldbookPage(
              name,
              offset: offset as int,
              revision: revision as String?,
              requestCurrent: requestCurrent,
            )
          : await reader.getWorldbook(name, requestCurrent: requestCurrent);
      // Catalog notifications use an asynchronous broadcast stream. Allow a
      // notification already queued by a writer to invalidate this result.
      await Future<void>(() {});
      _check(requestCurrent);
      if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
      return entries;
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  Future<Object?> _stageWorldbook(
    Map<String, Object?> params, {
    required String documentId,
    required int messageIndex,
    required ChatMessageRecord source,
    required CompatibilityScriptLease? nativeLease,
    required bool Function() requestCurrent,
    required Future<void> revoked,
  }) async {
    if (params['v'] != 1) TavernProtocol.fail(TavernError.invalid);
    final management = params['management'];
    if (management != null && params['stage'] == null) {
      if (management is! String ||
          !const {'delete', 'rebind', 'getOrCreate'}.contains(management)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      return _manageWorldbook(
        'worldbook.$management',
        {...params}
          ..remove('v')
          ..remove('management'),
        requestCurrent,
        revoked,
      );
    }
    final stage = params['stage'];
    final document = nativeLease == null
        ? null
        : chatCardEventDocumentIdentity(nativeLease.identity);
    if (stage == 'begin') {
      TavernProtocol.keys(params, const {
        'v',
        'stage',
        'name',
        'revision',
        'total',
        'management',
      });
      final name = params['name'];
      final revision = params['revision'];
      final total = params['total'];
      if (management != null &&
          management != 'create' &&
          management != 'upsert') {
        TavernProtocol.fail(TavernError.invalid);
      }
      if (name is! String ||
          !ChatCardWorldbookReader.isValidName(name) ||
          (management == null
              ? revision is! String || revision.isEmpty || revision.length > 128
              : revision != null) ||
          total is! int ||
          total < 0) {
        TavernProtocol.fail(TavernError.invalid);
      }
      if (total > ChatCardWorldbookPatch.maxSparseEntries) {
        TavernProtocol.fail(TavernError.limit);
      }
      final reader = await _requireWorldbookReader(requestCurrent);
      final baseline = management == null
          ? reader.bookAtRevision(name, revision! as String)
          : null;
      final catalogRevision = reader.catalogRevision;
      if (baseline != null &&
          baseline.entries.length > ChatCardWorldbookPatch.maxSparseEntries) {
        TavernProtocol.fail(TavernError.limit);
      }
      if (_worldbookTransactions.length >= 4 ||
          _worldbookTransactions.values.any(
            (item) => item.documentId == documentId,
          )) {
        throw StateError('busy');
      }
      late final _CardWorldbookTransaction transaction;
      transaction = _CardWorldbookTransaction(
        id: newOpaqueId(),
        documentId: documentId,
        document: document,
        messageIndex: messageIndex,
        name: name,
        revision: revision as String? ?? '',
        management: management as String?,
        total: total,
        scopeCurrent: () =>
            _current() &&
            (transaction.published ||
                transaction.committing && _worldbookBindingInFlight ||
                _worldbookScopeCurrent?.call() == true &&
                    identical(_worldbookReader, reader) &&
                    reader.catalogRevision == catalogRevision) &&
            _sourceMatches(messageIndex, source),
      );
      _worldbookTransactions[transaction.id] = transaction;
      void checkSource() {
        if (!transaction.isCurrent()) _closeWorldbookTransaction(transaction);
      }

      chat.addListener(checkSource);
      transaction.stopWatching = () => chat.removeListener(checkSource);
      transaction.timer = Timer(
        _CardWorldbookTransaction.lifetime,
        () => _closeWorldbookTransaction(transaction),
      );
      _watchWorldbookRequest(transaction, nativeLease);
      return {'transaction': transaction.id};
    }
    if (stage != 'append' && stage != 'commit' && stage != 'abort') {
      TavernProtocol.fail(TavernError.invalid);
    }
    TavernProtocol.keys(
      params,
      stage == 'append'
          ? const {'v', 'stage', 'transaction', 'offset', 'patches'}
          : const {'v', 'stage', 'transaction'},
    );
    final id = params['transaction'];
    if (id is! String || id.isEmpty || id.length > 128) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final transaction = _worldbookTransactions[id];
    if (transaction == null) {
      if (stage == 'abort') return {'aborted': false};
      TavernProtocol.fail(TavernError.stale);
    }
    if (transaction.documentId != documentId ||
        transaction.document != document ||
        transaction.messageIndex != messageIndex) {
      TavernProtocol.fail(TavernError.denied);
    }
    if (!transaction.isCurrent()) {
      _closeWorldbookTransaction(transaction);
      TavernProtocol.fail(TavernError.stale);
    }
    _watchWorldbookRequest(transaction, nativeLease);
    if (stage == 'abort') {
      _closeWorldbookTransaction(transaction);
      return {'aborted': true};
    }
    if (transaction.committing) TavernProtocol.fail(TavernError.stale);
    try {
      if (stage == 'append') {
        final offset = params['offset'];
        final patches = params['patches'];
        if (offset is! int || patches is! List<Object?>) {
          TavernProtocol.fail(TavernError.invalid);
        }
        transaction.append(offset, patches);
        return {'nextOffset': transaction.patches.length};
      }
      if (transaction.patches.length != transaction.total) {
        TavernProtocol.fail(TavernError.invalid);
      }
      transaction.committing = true;
      // Pass a snapshot: a timer or source revoke may clear the staging buffer.
      if (transaction.management != null) {
        return await _manageWorldbook(
          'worldbook.${transaction.management}',
          {'name': transaction.name, 'entries': List.of(transaction.patches)},
          () => transaction.isCurrent() && requestCurrent(),
          Future.any<void>([revoked, transaction.closed.future]),
          didPublish: () => transaction.published = true,
        );
      }
      return await _replaceWorldbook(
        {'name': transaction.name, 'entries': List.of(transaction.patches)},
        () => transaction.isCurrent() && requestCurrent(),
        Future.any<void>([revoked, transaction.closed.future]),
        expectedRevision: transaction.revision,
      );
    } catch (_) {
      _closeWorldbookTransaction(transaction);
      rethrow;
    } finally {
      if (stage == 'commit') _closeWorldbookTransaction(transaction);
    }
  }

  void _watchWorldbookRequest(
    _CardWorldbookTransaction transaction,
    CompatibilityScriptLease? lease,
  ) {
    if (lease == null) return;
    // A successful transport call ends normally; it does not revoke its draft.
    unawaited(
      lease.ended.then<void>((reason) {
        if (reason != null) _closeWorldbookTransaction(transaction);
      }),
    );
  }

  void _closeWorldbookTransaction(_CardWorldbookTransaction transaction) {
    if (!identical(_worldbookTransactions[transaction.id], transaction)) return;
    _worldbookTransactions.remove(transaction.id);
    transaction.close();
  }

  Future<Object?> _replaceWorldbook(
    Map<String, Object?> params,
    bool Function() requestCurrent,
    Future<void> revoked, {
    String? expectedRevision,
  }) async {
    TavernProtocol.keys(params, const {'name', 'entries'});
    final confirm = confirmWorldbookReplace;
    final token = _token;
    final session = _session;
    final repository = chat.resources;
    if (confirm == null ||
        token == null ||
        session == null ||
        repository == null) {
      throw StateError('unavailable');
    }
    final name = params['name'];
    final rawEntries = params['entries'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        rawEntries is! List) {
      throw StateError('invalid');
    }
    try {
      final reader = await _requireWorldbookReader(requestCurrent);
      final book = reader.bookAtRevision(
        name,
        expectedRevision ?? reader.revisionForName(name),
      );
      final catalogRevision = reader.catalogRevision;
      final sessionRevision = session.revision;
      final observedChanges = _worldbookChangeCount;
      var committed = false;
      bool current() =>
          requestCurrent() &&
          (committed ||
              _worldbookScopeCurrent?.call() == true &&
                  identical(_worldbookReader, reader) &&
                  reader.catalogRevision == catalogRevision);
      final patch = ChatCardWorldbookPatch(
        repository: repository,
        approvedCatalogBookIds: _approvedCatalogBookIds,
        currentContextIdentity: () => _token,
        currentSelection: () => session.resources,
        isCurrent: () => _current(),
        publishGuarded:
            ({
              required expectedCatalogRevision,
              required checkCurrent,
              required update,
            }) {
              if (expectedCatalogRevision != catalogRevision) {
                throw const ResourceCatalogException(
                  ResourceCatalogIssue.conflict,
                );
              }
              checkCurrent();
              return update();
            },
      );
      final edit = await patch.prepareSparse(
        contextIdentity: token,
        selection: session.resources,
        baseline: book,
        expectedCatalogRevision: catalogRevision,
        patches: rawEntries,
        requestCurrent: current,
        allowAppend: expectedRevision != null,
      );
      if (!edit.hasChanges) return {'updated': false};
      final confirmed = await confirm(
        edit,
        isCurrent: current,
        revoked: revoked,
      );
      final approval = patch.approve(edit, confirmedSharedMutation: confirmed);
      _worldbookUpdatesInFlight++;
      _worldbookBindingInFlight = true;
      try {
        final result = await patch.commit(
          edit,
          approval: approval,
          publishSession: (value, checkCurrent) async {
            await chat.commitCardResourceSelection(
              token,
              value,
              expectedRevision: sessionRevision,
              isCurrent: () {
                checkCurrent();
                return current();
              },
            );
          },
        );
        committed = true;
        _check(requestCurrent);
        await _reloadManagedWorldbookReader(requestCurrent);
        final saved = result.worldbooks
            .where((item) => item.id == book.id)
            .single;
        final exported = TavernResourceDtoMapper.worldbookEntries(saved);
        final entries = <String, Object?>{};
        for (final (index, entry) in saved.entries.indexed) {
          final uid = exported[index]['uid'];
          if (uid is int) {
            entries['$uid'] = projectStWorldInfoEntry(
              entry,
              uid: uid,
              displayIndex: index,
            );
          }
        }
        unawaited(
          dispatchHostEvent('worldinfo_updated', [
            name,
            {'entries': entries},
          ]).then<void>((_) {}, onError: (Object _) {}),
        );
        return {'updated': true};
      } finally {
        _worldbookBindingInFlight = false;
        _worldbookUpdatesInFlight--;
        if (_worldbookChangeCount != observedChanges) {
          _invalidateWorldbooks(force: true);
        }
      }
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ResourceCatalogException catch (failure) {
      throw StateError(switch (failure.issue) {
        ResourceCatalogIssue.conflict => 'conflict',
        ResourceCatalogIssue.tooLarge => 'limit',
        ResourceCatalogIssue.invalid => 'invalid',
        _ => 'unavailable',
      });
    } on StateError {
      rethrow;
    } on Object {
      throw StateError('unavailable');
    }
  }

  /// Adds the native request deadline and cancellation signal. Only this
  /// entry point can reach the optional structural owner or generation
  /// coordinator, and neither is inferred from script data.
  Future<Object?> dispatchTrusted(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) async {
    final native = _nativeMethods[method];
    if (native != null && !supportedNativeMethods.contains(native)) {
      throw StateError('unavailable');
    }
    final nativeCall = _nativeCall(method, params);
    // 可信本地入口复用与原生相同的租约、权限和并发检查，但不套用线上
    // JSON 字节上限；世界书稀疏写入与本地存储有自己的有界预算。
    final call = _operationCall(nativeCall.$1, nativeCall.$2);
    try {
      return await _dispatchWithLease(call.$1, call.$2, request: request);
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  Future<Object?> _dispatchWithLease(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) async {
    _check();
    if (_requests.length >= 16) throw StateError('busy');
    _validateDocument(request.documentId);
    final session = _session!;
    final nativeIdentity = request._nativeLease?.identity;
    if (nativeIdentity != null) {
      if (nativeIdentity.sessionId != session.id) throw StateError('stale');
      final document = chatCardEventDocumentIdentity(nativeIdentity);
      for (final transaction in _worldbookTransactions.values.toList()) {
        if (transaction.document?.frameId == document.frameId &&
            transaction.document != document) {
          _closeWorldbookTransaction(transaction);
        }
      }
    }
    final source = session.messageStream.messageAt(request.messageIndex);
    if (source == null) throw StateError('stale');
    final mutatesSource = const {
      'chat.create',
      'chat.delete',
      'chat.rotate',
      'chat.set',
    }.contains(method);
    final lease = _CardScriptRequestLease(
      request,
      () =>
          _current() &&
          (mutatesSource || _sourceMatches(request.messageIndex, source)),
    );
    _requests.add(lease);
    void checkActivation() => lease.isCurrent();
    chat.addListener(checkActivation);
    try {
      // Give an already completed revocation future a chance to close the
      // lease before calling any owner.
      await Future<void>.value();
      _check(lease.isCurrent);
      bool sourceCurrent() =>
          lease.isCurrent() && _sourceMatches(request.messageIndex, source);
      final scoped = ChatCardScriptRequestContext._(
        messageIndex: request.messageIndex,
        documentId: request.documentId,
        isCurrent: sourceCurrent,
        deadline: request.deadline,
        revoked: lease.revoked,
        nativeLease: request._nativeLease,
      );
      late final Future<Object?> work;
      switch (method) {
        case 'ui.popup':
        case 'ui.notice':
        case 'ui.notice.clear':
          work = _dispatchInteraction(method, params, scoped);
        case 'chat.create':
        case 'chat.delete':
        case 'chat.rotate':
          if (!_enableStructuralWrites) throw StateError('unavailable');
          _check(sourceCurrent);
          work = _write(
            method,
            params,
            request.messageIndex,
            request.documentId,
            lease.isCurrent,
            structuralRequest: scoped,
          );
        case 'event.subscribe':
        case 'event.unsubscribe':
        case 'event.emit':
        case 'event.emitAndWait':
        case 'event.ack':
          _check(sourceCurrent);
          work = _dispatchEvent(method, _safe(params), request._nativeLease);
        case 'generate.start':
        case 'generate.raw':
        case 'generate.cancel':
          final coordinator = _generationCoordinator;
          if (coordinator == null) throw StateError('unavailable');
          _check(sourceCurrent);
          work = _generate(method, params, coordinator, scoped);
        default:
          _check(sourceCurrent);
          work = _dispatchOperation(
            method,
            params,
            messageIndex: request.messageIndex,
            documentId: request.documentId,
            requestCurrent:
                method == 'chat.set' ||
                    method == 'vars.set' ||
                    method == 'vars.get' ||
                    method == 'vars.replace'
                ? lease.isCurrent
                : sourceCurrent,
            requestRevoked: scoped.revoked,
            nativeLease: scoped.nativeLease,
          );
      }
      // Keep the real work Future attached to the native budget. The native
      // registry settles the RPC on cancellation without releasing work slots
      // occupied by uncancellable approval or persistence awaits.
      final result = await work;
      // The structural owner may move/remove the source in its own commit.
      // Only the document and activation must still be current for its ACK.
      _check(lease.isCurrent);
      return result;
    } finally {
      lease.finish();
      _requests.remove(lease);
      chat.removeListener(checkActivation);
    }
  }

  Future<Object?> _dispatchEvent(
    String method,
    Map<String, Object?> params,
    CompatibilityScriptLease? lease,
  ) async {
    final adapter = _eventAdapter;
    if (adapter == null || lease == null || !lease.isCurrent()) {
      throw StateError('unavailable');
    }
    final identity = chatCardEventDocumentIdentity(lease.identity);
    final session = _session;
    final token = _token;
    if (session == null ||
        token == null ||
        identity.sessionId != session.id ||
        identity.epoch != adapter.epoch) {
      throw StateError('unavailable');
    }
    _attachEventDocument(adapter, identity);
    try {
      return await adapter.dispatch(
        method,
        params,
        identity: lease.identity,
        lease: lease,
      );
    } on ChatCardEventException catch (failure) {
      throw StateError(switch (failure.code) {
        ChatCardEventError.invalidArgument => 'invalid',
        ChatCardEventError.limitExceeded => 'limit',
        _ => 'unavailable',
      });
    }
  }

  void _attachEventDocument(
    ChatCardEventAdapter adapter,
    ChatCardEventDocumentIdentity identity,
  ) {
    final prior = _eventDocuments[identity.frameId];
    if (prior != null && prior != identity) {
      adapter.revokeDocument(prior);
      _eventDocuments.remove(identity.frameId);
    }
    bool current() =>
        _current() &&
        _session?.id == identity.sessionId &&
        adapter.epoch == identity.epoch &&
        _eventDocuments[identity.frameId] == identity;
    if (prior == identity) {
      if (!current()) {
        adapter.revokeDocument(identity);
        _eventDocuments.remove(identity.frameId);
        throw StateError('unavailable');
      }
      return;
    }
    _eventDocuments[identity.frameId] = identity;
    try {
      adapter.attachDocument(identity, isCurrent: current);
    } on Object {
      _eventDocuments.remove(identity.frameId);
      rethrow;
    }
  }

  /// Trusted host lifecycle dispatch. Only application code may call this;
  /// script requests can only emit custom document-local events above.
  Future<ChatCardEventReport> dispatchHostEvent(
    String event,
    List<Object?> args, {
    ChatCardEventDocumentIdentity? target,
    bool Function()? requestCurrent,
  }) {
    final adapter = _eventAdapter;
    if (adapter == null) throw StateError('unavailable');
    if (target != null) _attachEventDocument(adapter, target);
    return adapter.dispatchHost(
      event,
      args,
      target: target,
      requestCurrent: requestCurrent,
    );
  }

  /// Trusted ACK entry for the platform script-event callback. The document
  /// identity must be copied from the original native delivery, never from
  /// script JSON.
  bool acknowledgeScriptEvent(
    ChatCardEventDocumentIdentity document, {
    required String eventId,
    required bool ok,
  }) {
    final adapter = _eventAdapter;
    if (adapter == null || !_current()) return false;
    return adapter.acknowledge(document, eventId: eventId, ok: ok);
  }

  void revokeEventDocument(ChatCardEventDocumentIdentity identity) {
    final owner = _interactionOwners.remove(identity.documentLeaseId);
    if (owner != null) {
      unawaited(interactionService?.clearNotices(owner: owner));
    }
    for (final transaction in _worldbookTransactions.values.toList()) {
      if (transaction.document == identity) {
        _closeWorldbookTransaction(transaction);
      }
    }
    _eventAdapter?.revokeDocument(identity);
    if (_eventDocuments[identity.frameId] == identity) {
      _eventDocuments.remove(identity.frameId);
    }
  }

  static void _validateDocument(String documentId) {
    if (documentId.isEmpty || documentId.length > 4096) {
      throw StateError('invalid');
    }
  }

  /// Legacy local callers retain their narrower, non-structural authority.
  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
  }) => _dispatchOperation(
    method,
    params,
    messageIndex: messageIndex,
    documentId: documentId,
    requestCurrent: requestCurrent,
  );

  Future<Object?> _dispatchOperation(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
    Future<void>? requestRevoked,
    CompatibilityScriptLease? nativeLease,
  }) async {
    _check(requestCurrent);
    _validateDocument(documentId);
    final source = _session!.messageStream.messageAt(messageIndex);
    if (source == null) throw StateError('stale');
    switch (method) {
      case 'resource.document':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        if (params['op'] == 'sessionSettings.set') {
          return _writeSessionSampling(
            params,
            documentId,
            requestCurrent,
            requestRevoked ?? _neverRevoked,
          );
        }
        return _resourceDocument(params, documentId, requestCurrent);
      case 'chat.draft.get':
        _keys(params, const {});
        if (requestCurrent == null ||
            nativeLease == null ||
            !nativeLease.isCurrent()) {
          throw StateError('unavailable');
        }
        return _readComposer(requestCurrent);
      case 'chat.draft.set':
        if (requestCurrent == null ||
            nativeLease == null ||
            !nativeLease.isCurrent()) {
          throw StateError('unavailable');
        }
        return _fillComposer(params, requestCurrent);
      case 'state.flush':
        if (requestCurrent == null) throw StateError('unavailable');
        _keys(params, const {'revision'});
        if (params['revision'] != _session.revision) throw StateError('stale');
        final flushed = await _persistCurrent(requestCurrent);
        if (params['revision'] != flushed) throw StateError('stale');
        return {'revision': flushed};
      case 'chat.get':
        _keys(params, const {});
        return {
          'messages': [
            for (final message in _session.messageStream.messages)
              {
                'name': message.name,
                'role': message.role.value,
                'is_hidden': message.hidden,
                'swipe_id': message.swipeId,
                'swipes': message.swipes,
                'swipes_data': message.variables,
                'swipes_info': message.swipeInfo,
              },
          ],
        };
      case 'chat.set':
      case 'vars.set':
        if (requestCurrent == null) throw StateError('unavailable');
        return _write(
          method,
          params,
          messageIndex,
          documentId,
          requestCurrent,
          revoked: requestRevoked ?? _neverRevoked,
          canWriteCandidateVariables:
              method == 'chat.set' &&
              nativeLease != null &&
              nativeLease.isCurrent() &&
              nativeCapabilities['vars.write.message'] == true,
        );
      case 'vars.get':
        if (requestCurrent == null) throw StateError('unavailable');
        return _readVariables(params, messageIndex, requestCurrent);
      case 'vars.replace':
        if (requestCurrent == null) throw StateError('unavailable');
        return _replaceVariables(
          params,
          messageIndex,
          documentId,
          requestCurrent,
          requestRevoked ?? _neverRevoked,
        );
      case 'chat.create':
      case 'chat.delete':
      case 'chat.rotate':
        // Passing a reordered stream would silently keep the original order;
        // changing its length is rejected by commitCardScriptStream. Even an
        // apparent no-op must not advertise a structural capability we lack.
        throw StateError('unavailable');
      case 'worldbook.settings.set':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        return _writeWorldbookSettings(
          params,
          documentId,
          requestCurrent,
          requestRevoked ?? _neverRevoked,
        );
      case 'worldbook.get':
        if (requestCurrent == null) throw StateError('unavailable');
        return _getWorldbook(_safe(params), requestCurrent);
      case 'worldbook.document':
        if (requestCurrent == null) throw StateError('unavailable');
        return params.containsKey('offset')
            ? _getWorldbookDocumentPage(_safe(params), requestCurrent)
            : _getWorldbookDocument(_safe(params), requestCurrent);
      case 'worldbook.replace':
        if (requestCurrent == null || confirmWorldbookReplace == null) {
          throw StateError('unavailable');
        }
        final input = _safe(params);
        final revoked = requestRevoked ?? _neverRevoked;
        if (input.containsKey('v')) {
          return _stageWorldbook(
            input,
            documentId: documentId,
            messageIndex: messageIndex,
            source: source,
            nativeLease: nativeLease,
            requestCurrent: requestCurrent,
            revoked: revoked,
          );
        }
        return _replaceWorldbook(input, requestCurrent, revoked);
      case 'worldbook.entries':
        if (params.containsKey('offset')) {
          if (requestCurrent == null) throw StateError('unavailable');
          return _getLegacyWorldbookPage(_safe(params), requestCurrent);
        }
        return _readWorldbooks(method, _safe(params), requestCurrent);
      case 'worldbook.character':
      case 'worldbook.settings':
        return _readWorldbooks(method, _safe(params), requestCurrent);
      case 'character.get':
        _keys(params, const {});
        return _currentCharacterData;
      case 'persona.get':
        _keys(params, const {});
        final persona = _session.persona;
        if (persona == null) throw StateError('unavailable');
        return TavernResourceDtoMapper.persona(
          persona,
          isDefault: _session.personaId == null,
        );
      case 'preset.get':
        _keys(params, const {});
        final session = _session;
        final repository = chat.resources;
        if (repository == null) throw StateError('unavailable');
        final selection = session.resources;
        final global = await repository.loadForCharacter(
          characterId: session.character.id,
          presetId: selection.presetId,
          useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
        );
        _check(requestCurrent);
        if (session.resources != selection) throw StateError('stale');
        final catalog = selection.effectiveCatalog(global);
        final presetId = selection.presetMode == ChatPresetMode.none
            ? null
            : selection.presetMode == ChatPresetMode.selected
            ? selection.presetId
            : catalog.defaultPresetId;
        final preset = presetId == null
            ? null
            : catalog.presets.where((item) => item.id == presetId).firstOrNull;
        if (preset == null) throw StateError('unavailable');
        return TavernResourceDtoMapper.preset(preset);
      case 'session.resources':
        _keys(params, const {});
        final session = _session;
        return {
          'sessionId': session.id,
          'characterId': session.character.id,
          'presetMode': session.resources.presetMode.name,
          'presetId': session.resources.presetId,
          'characterWorldbookId': session.resources.characterWorldbookId,
          'worldbookIds': List<String>.of(session.resources.worldbookIds),
          'regexRuleIds': List<String>.of(session.resources.regexRuleIds),
          'quickPhraseIds': List<String>.of(session.resources.quickPhraseIds),
          'worldbookSettings': TavernResourceDtoMapper.lorebookSettings(
            session.worldbookSettings,
          ),
        };
      case 'worldbook.globalNames':
        _keys(params, const {});
        final token = _token;
        final repository = chat.resources;
        if (token == null ||
            repository == null ||
            !chat.isSettingsCurrent(token)) {
          throw StateError('unavailable');
        }
        _check(requestCurrent);
        final selection = _session.resources;
        final global = await repository.load();
        _check(requestCurrent);
        if (_session.resources != selection) throw StateError('stale');
        final catalog = selection.effectiveCatalog(global);
        if (!chat.isSettingsCurrent(token) ||
            !identical(chat.currentSession, _session)) {
          throw StateError('stale');
        }
        return {
          'names': List<String>.unmodifiable(
            catalog.worldbooks.map((book) => book.name),
          ),
        };
      case 'worldbook.names':
        _keys(params, const {});
        final reader = await _requireWorldbookReader(requestCurrent);
        return {'names': reader.getWorldbookNames()};
      case 'worldbook.characterNames':
        _keys(params, const {'name'});
        final reader = await _requireWorldbookReader(requestCurrent);
        final character = params['name'] ?? 'current';
        if (character != 'current' && character != _session.character.name) {
          throw StateError('unavailable');
        }
        return reader.getCharWorldbookNames('current');
      case 'worldbook.chatName':
        _keys(params, const {'name'});
        final reader = await _requireWorldbookReader(requestCurrent);
        final chatName = params['name'] ?? 'current';
        if (chatName != 'current' && chatName != _session.id) {
          throw StateError('unavailable');
        }
        return {'name': reader.getChatWorldbookName('current')};
      case 'storage.set':
      case 'storage.remove':
      case 'storage.clear':
      case 'storage.reset':
        return _handleStorage(method, params, requestCurrent);
      case 'slash.trigger':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        _keys(params, const {'command'});
        final command = params['command'];
        if (command is! String) throw StateError('invalid');
        final executor = _slashExecutor(
          messageIndex: messageIndex,
          documentId: documentId,
          requestCurrent: requestCurrent,
          requestRevoked: requestRevoked,
          lease: nativeLease,
        );
        try {
          return await executor.execute(command, lease: nativeLease);
        } on ChatCardSlashException catch (failure) {
          throw StateError(switch (failure.code) {
            ChatCardSlashError.invalidSyntax ||
            ChatCardSlashError.unsupportedCommand ||
            ChatCardSlashError.unsupportedArguments ||
            ChatCardSlashError.nonAtomic ||
            ChatCardSlashError.invalidValue => 'invalid',
            ChatCardSlashError.saveFailed => 'save_failed',
            _ => failure.code.name,
          });
        }
      case 'prompt.inject':
        if (requestCurrent == null) throw StateError('unavailable');
        return _applyPromptInjection(_safe(params), requestCurrent);
      case 'script.buttons.set':
        if (requestCurrent == null) throw StateError('unavailable');
        return _replaceScriptButtons(
          _safe(params),
          messageIndex: messageIndex,
          requestCurrent: requestCurrent,
          revoked: requestRevoked ?? _neverRevoked,
        );
      case 'generate.start':
      case 'generate.raw':
      case 'generate.cancel':
        // A supplied callback is not UI approval or end-to-end cancellation.
        throw StateError('unavailable');
      default:
        throw StateError('unavailable');
    }
  }

  /// Single durable persistence entry shared by `state.flush` and `/flush`.
  Future<int> _persistCurrent(bool Function() requestCurrent) async {
    if (!await chat.flush()) throw StateError('save_failed');
    _check(requestCurrent);
    return _session!.revision;
  }

  static const _slashSystemName = 'System';

  /// Builds the slash executor for one native request. Every callback resolves
  /// to a private owner of this activation, so the closed grammar cannot reach
  /// another session, an unconfirmed structural write or a live-stream edit.
  ChatCardSlashCommands _slashExecutor({
    required int messageIndex,
    required String documentId,
    required bool Function() requestCurrent,
    required Future<void>? requestRevoked,
    required CompatibilityScriptLease lease,
  }) {
    final session = _session!;
    final source = session.messageStream.messageAt(messageIndex);
    if (source == null) throw StateError('stale');
    final request = ChatCardScriptRequestContext._(
      messageIndex: messageIndex,
      documentId: documentId,
      isCurrent: requestCurrent,
      deadline: DateTime.now().add(lease.remainingTime),
      revoked: requestRevoked ?? lease.ended.then<void>((_) {}),
      nativeLease: lease,
    );
    String opId(String kind) => 'slash-$kind-${newOpaqueId()}';

    Future<int> commitVariables(
      int expectedRevision,
      Map<String, Object?> values,
    ) async {
      final revision = await _commitChatVariables(
        expectedRevision,
        values,
        requestCurrent,
      );
      if (revision <= expectedRevision) throw StateError('save_failed');
      return revision;
    }

    final structural = _enableStructuralWrites && confirmStructural != null;
    FutureOr<bool> sendAndTrigger(
      CompatibilityScriptLease sourceLease,
      ChatCardSlashSendAndTrigger effect,
    ) {
      _check(requestCurrent);
      if (!sourceLease.isCurrent() ||
          session.revision != effect.expectedRevision) {
        return false;
      }
      if (effect.variables != null) {
        return _sendSlashWithVariables(effect, request, source);
      }
      if (_token == null) return false;
      final token = _token;
      return chat.sendCardMessageAndGenerate(
        effect.text,
        isAuthorized: () =>
            _current(requestCurrent) &&
            sourceLease.isCurrent() &&
            identical(chat.currentSession, session) &&
            chat.isSettingsCurrent(token) &&
            session.revision == effect.expectedRevision,
      );
    }

    Future<int?> append(
      int expectedRevision,
      ChatCardSlashSpeaker speaker,
      String text,
    ) async {
      if (!structural) return null;
      _check(requestCurrent);
      final system = speaker == ChatCardSlashSpeaker.system;
      return _commitStructural(
        'chat.create',
        {
          'messages': [
            <String, Object?>{
              'role': system ? 'system' : 'assistant',
              'message': text,
              if (system) ...{
                'name': _slashSystemName,
                // A stored system row is projected as narrator only through
                // its public info marker; without it it would read as a reply.
                'extra': <String, Object?>{'type': 'narrator'},
              },
            },
          ],
          'options': <String, Object?>{},
          'opId': opId('create'),
          'expectedRevision': expectedRevision,
        },
        expectedRevision,
        request,
        source,
      );
    }

    Future<int?> remove(int expectedRevision, int? index) async {
      if (!structural) return null;
      _check(requestCurrent);
      final count = session.messageStream.messages.length;
      final target = index ?? count - 1;
      if (target < 0 || target >= count) throw StateError('invalid');
      return _commitStructural(
        'chat.delete',
        {
          'message_ids': [target],
          'options': <String, Object?>{},
          'opId': opId('delete'),
          'expectedRevision': expectedRevision,
        },
        expectedRevision,
        request,
        source,
      );
    }

    bool run(ChatCardSlashGeneration kind) {
      _check(requestCurrent);
      return switch (kind) {
        ChatCardSlashGeneration.continueLast => chat.continueLast(),
        ChatCardSlashGeneration.regenerate => chat.regenerateLast(),
        // The VM stops the current turn and revokes plugin and card jobs.
        ChatCardSlashGeneration.stop => _stopGeneration(),
      };
    }

    return ChatCardSlashCommands(
      isAuthorized: () => _current(requestCurrent),
      readChatVariables: (_) {
        _check(requestCurrent);
        return (
          revision: session.revision,
          values: Map<String, Object?>.of(session.messageStream.chatVariables),
        );
      },
      writeChatVariables: (_, expectedRevision, values) =>
          commitVariables(expectedRevision, values),
      readScopedVariables: readScopedVariables == null
          ? null
          : (_, scope) async {
              _check(requestCurrent);
              if (scope != 'global') throw StateError('invalid');
              final values = await readScopedVariables!(scope);
              _check(requestCurrent);
              return Map<String, Object?>.unmodifiable(values);
            },
      // Only a writer that can validate the revision it is handed and return
      // the committed scope revision may be exposed to `/setglobalvar`.
      writeScopedVariables: writeScopedVariables == null
          ? null
          : (_, expectedRevision, scope, values) async {
              _check(requestCurrent);
              if (scope != 'global') throw StateError('invalid');
              final revision = await writeScopedVariables!(
                scope,
                values,
                opId: opId('scope'),
                expectedRevision: expectedRevision,
                isCurrent: () => _current(requestCurrent),
                revoked: request.revoked,
              );
              _check(requestCurrent);
              return revision;
            },
      flushSession: (_, expectedRevision) async {
        _check(requestCurrent);
        if (session.revision != expectedRevision) throw StateError('stale');
        return _persistCurrent(requestCurrent);
      },
      appendMessage: structural
          ? (_, expectedRevision, speaker, text) =>
                append(expectedRevision, speaker, text)
          : null,
      deleteMessage: structural
          ? (_, expectedRevision, index) => remove(expectedRevision, index)
          : null,
      generate: (_, kind) => run(kind),
      confirmEffect: (lease, effect) async =>
          _current(requestCurrent) && lease.isCurrent(),
      sendMessage: structural
          ? (lease, effect) async {
              if (!_current(requestCurrent) ||
                  !lease.isCurrent() ||
                  session.revision != effect.expectedRevision) {
                return false;
              }
              // 酒馆的独立 /send 仅追加用户消息；生成由 /trigger 发起。
              final revision = await _commitStructural(
                'chat.create',
                {
                  'messages': [
                    <String, Object?>{'role': 'user', 'message': effect.text},
                  ],
                  'opId': opId('send'),
                  'expectedRevision': effect.expectedRevision,
                },
                effect.expectedRevision,
                request,
                source,
              );
              return revision == effect.expectedRevision + 1;
            }
          : null,
      sendAndTrigger: sendAndTrigger,
      runTrigger: (lease, effect) {
        if (!_current(requestCurrent) || !lease.isCurrent()) {
          throw StateError('revoked');
        }
        final accepted = chat.triggerCardReply(effect.expectedRevision);
        if (!accepted) throw StateError('unavailable');
        return '';
      },
    );
  }

  Future<Map<String, Object?>> _getLegacyWorldbookPage(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    TavernProtocol.keys(
      params,
      params.containsKey('revision')
          ? const {'name', 'options', 'offset', 'revision'}
          : const {'name', 'options', 'offset'},
    );
    final name = params['name'];
    final offset = params['offset'];
    final revision = params['revision'];
    final options = _map(params['options']);
    _keys(options, const {'filter'});
    final filter = options['filter'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        offset is! int ||
        offset < 0 ||
        offset > ChatCardWorldbookReader.maxBookEntries ||
        (params.containsKey('revision') &&
            (revision is! String ||
                revision.isEmpty ||
                revision.length > 128)) ||
        (options.containsKey('filter') &&
            filter != 'none' &&
            filter is! Map<String, Object?>)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    final book = reader.bookForName(name);
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final entries = _lorebookEntries(book);
    final page = await reader.getProjectedPage(
      name,
      entries: filter is Map<String, Object?>
          ? entries
                .where(
                  (entry) => filter.entries.every(
                    (condition) =>
                        entry.containsKey(condition.key) &&
                        jsonEncode(_canonical(entry[condition.key])) ==
                            jsonEncode(_canonical(condition.value)),
                  ),
                )
                .toList()
          : entries,
      options: _canonical(options) as Map<String, Object?>,
      offset: offset,
      revision: revision as String?,
      requestCurrent: requestCurrent,
    );
    await Future<void>(() {});
    _check(requestCurrent);
    if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
    return page;
  }

  Future<Object?> _readWorldbooks(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    final session = _session!;
    final selection = session.resources;
    final settings = session.worldbookSettings;
    _keys(params, switch (method) {
      'worldbook.entries' => const {'name', 'options'},
      'worldbook.character' => const {'options'},
      _ => const <String>{},
    });
    final options = _map(params['options'] ?? <String, Object?>{});
    if (method == 'worldbook.entries') {
      _keys(options, const {'filter'});
      if (params['name'] is! String || (params['name'] as String).isEmpty) {
        throw StateError('invalid');
      }
      if (options.containsKey('filter') &&
          options['filter'] != 'none' &&
          options['filter'] is! Map<String, Object?>) {
        throw StateError('invalid');
      }
    } else if (method == 'worldbook.character') {
      _keys(options, const {'name', 'type'});
      final name = options['name'] ?? 'current';
      if (name != 'current' && name != session.character.name) {
        throw StateError('unavailable');
      }
      if (!const {
        'all',
        'primary',
        'additional',
      }.contains(options['type'] ?? 'all')) {
        throw StateError('invalid');
      }
    }
    if (method == 'worldbook.settings') {
      return TavernResourceDtoMapper.lorebookSettings(settings);
    }
    final repository = chat.resources;
    if (repository == null) throw StateError('unavailable');
    if (_worldbooksInvalidated || _worldbookScopeCurrent?.call() == false) {
      throw StateError('stale');
    }
    try {
      if (_worldbookPreparation != null) {
        await _worldbookPreparation;
        _check(requestCurrent);
        if (_worldbooksInvalidated || _worldbookScopeCurrent?.call() != true) {
          throw StateError('stale');
        }
      }
      final cachedReader =
          _worldbookReader != null && _worldbookScopeCurrent?.call() == true
          ? _worldbookReader
          : null;
      if (cachedReader != null && method == 'worldbook.entries') {
        final book = cachedReader.bookForName(params['name'] as String);
        if (book != null) {
          final entries = _lorebookEntries(book);
          await Future<void>(() {});
          _check(requestCurrent);
          if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
          final filter = options['filter'];
          if (filter is Map<String, Object?>) {
            return ChatCardWorldbookReader.copyEntries(
              entries
                  .where(
                    (entry) => filter.entries.every(
                      (condition) =>
                          entry.containsKey(condition.key) &&
                          jsonEncode(_canonical(entry[condition.key])) ==
                              jsonEncode(_canonical(condition.value)),
                    ),
                  )
                  .toList(),
            );
          }
          return ChatCardWorldbookReader.copyEntries(entries);
        }
      }
      final global = await repository.loadForCharacter(
        characterId: session.character.id,
        presetId: selection.presetId,
        useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
      );
      final catalog = selection.effectiveCatalog(global);
      await Future<void>(() {});
      _check(requestCurrent);
      if (_worldbooksInvalidated ||
          session.resources != selection ||
          session.worldbookSettings != settings) {
        throw StateError('stale');
      }
      final ids = {?selection.characterWorldbookId, ...selection.worldbookIds};
      final selected = catalog.worldbooks
          .where((book) => ids.contains(book.id))
          .toList();
      if (method == 'worldbook.character') {
        String nameFor(String id) {
          final matches = selected.where((book) => book.id == id);
          if (matches.length != 1) throw StateError('unavailable');
          return matches.single.name;
        }

        final primary = selection.characterWorldbookId;
        return {
          'primary':
              primary == null || !selected.any((book) => book.id == primary)
              ? null
              : nameFor(primary),
          'additional': [
            for (final id in selection.worldbookIds)
              if (id != primary) nameFor(id),
          ],
        };
      }
      final matches = selected.where((book) => book.name == params['name']);
      if (matches.length != 1) throw StateError('unavailable');
      final entries = _lorebookEntries(matches.single);
      final filter = options['filter'];
      if (filter is Map<String, Object?>) {
        return ChatCardWorldbookReader.copyEntries(
          entries
              .where(
                (entry) => filter.entries.every(
                  (condition) =>
                      entry.containsKey(condition.key) &&
                      jsonEncode(_canonical(entry[condition.key])) ==
                          jsonEncode(_canonical(condition.value)),
                ),
              )
              .toList(),
        );
      }
      return ChatCardWorldbookReader.copyEntries(entries);
    } on StateError {
      rethrow;
    } on Object {
      throw StateError('unavailable');
    }
  }

  static List<Map<String, Object?>> _lorebookEntries(Worldbook book) {
    final mapped = TavernResourceDtoMapper.worldbookEntries(book);
    return [
      for (final (index, entry) in book.entries.indexed)
        () {
          final value = mapped[index];
          final strategy = value['strategy']! as Map<String, Object?>;
          final position = value['position']! as Map<String, Object?>;
          final secondary = strategy['keys_secondary']! as Map<String, Object?>;
          if (position['type'] == 'outlet') throw StateError('unavailable');
          return <String, Object?>{
            'uid': value['uid'],
            'display_index': index,
            'comment': entry.name,
            'enabled': entry.enabled,
            'type': strategy['type'],
            'position': position['type'] == 'at_depth'
                ? 'at_depth_as_${position['role']}'
                : position['type'],
            'depth': position['type'] == 'at_depth' ? entry.depth : null,
            'order': entry.order,
            'probability': value['probability'],
            'keys': entry.keys,
            'key': entry.keys,
            'logic': secondary['logic'],
            'filters': entry.secondaryKeys,
            'filter': entry.secondaryKeys,
            'scan_depth': strategy['scan_depth'],
            'case_sensitive': entry.caseSensitive ?? 'same_as_global',
            'match_whole_words': entry.matchWholeWords ?? 'same_as_global',
            'use_group_scoring': entry.compatibility.useGroupScoring,
            'automation_id': entry.compatibility.automationId.isEmpty
                ? null
                : entry.compatibility.automationId,
            'exclude_recursion': entry.excludeRecursion,
            'prevent_recursion': entry.preventRecursion,
            'delay_until_recursion': entry.delayUntilRecursion
                ? entry.recursionDelayLevel
                : false,
            'content': entry.content,
            'group': entry.group,
            'group_prioritized': entry.groupOverride,
            'group_weight': entry.groupWeight,
            'sticky': entry.sticky,
            'cooldown': entry.cooldown,
            'delay': entry.delay,
          };
        }(),
    ];
  }

  static final Future<void> _neverRevoked = Completer<void>().future;

  Future<T> _serializeWrite<T>(
    ChatSession session,
    Future<T> Function(bool Function() isCurrent) operation, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    var ended = false;
    final cancellation = revoked.then<void>(
      (_) {
        ended = true;
      },
      onError: (Object _) {
        ended = true;
      },
    );
    bool current() => !ended && _current(isCurrent);
    // 修订和候选只在提交前检查；本次写入可以合法改变它们。
    return _sessionVariableWriter.serialize<T>(
      session,
      () => operation(current),
      isCurrent: current,
      revoked: cancellation,
    );
  }

  static void _keys(Map<String, Object?> value, Set<String> allowed) {
    if (value.keys.any((key) => !allowed.contains(key))) {
      throw StateError('unavailable');
    }
  }

  static Map<String, Object?> _map(Object? value) {
    if (value is! Map<String, Object?>) throw StateError('invalid');
    return value;
  }

  static Map<String, Object?> _safe(Map<String, Object?> value) {
    try {
      return VariableValues(value).entries;
    } on Object {
      throw StateError('invalid');
    }
  }

  static Object? _canonical(Object? value) {
    if (value is Map<String, Object?>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList(growable: false);
    return value;
  }
}

/// Bounded in-memory draft. Chunks never reach the resource catalog.
final class _CardWorldbookTransaction {
  _CardWorldbookTransaction({
    required this.id,
    required this.documentId,
    required this.document,
    required this.messageIndex,
    required this.name,
    required this.revision,
    this.management,
    required this.total,
    required this.scopeCurrent,
  });

  static const lifetime = Duration(seconds: 30);
  final String id;
  final String documentId;
  final ChatCardEventDocumentIdentity? document;
  final int messageIndex;
  final String name;
  final String revision;
  final String? management;
  final int total;
  final bool Function() scopeCurrent;
  final patches = <Map<String, Object?>>[];
  final _uids = <int>{};
  final _age = Stopwatch()..start();
  final closed = Completer<void>();
  Timer? timer;
  void Function()? stopWatching;
  bool committing = false;
  bool published = false;
  int _bytes = 2;
  int _chunks = 0;

  bool isCurrent() {
    if (closed.isCompleted || _age.elapsed >= lifetime) return false;
    try {
      return scopeCurrent();
    } catch (_) {
      return false;
    }
  }

  void append(int offset, List<Object?> values) {
    if (offset != patches.length ||
        values.isEmpty ||
        offset + values.length > total) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (++_chunks > 256) TavernProtocol.fail(TavernError.limit);
    for (final patch in ChatCardWorldbookPatch.freezeSparse(values)) {
      if (!_uids.add(patch['uid']! as int)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      _bytes +=
          utf8.encode(jsonEncode(patch)).length + (patches.isEmpty ? 0 : 1);
      if (_bytes > ChatCardWorldbookPatch.maxSparseBytes) {
        TavernProtocol.fail(TavernError.limit);
      }
      patches.add(patch);
    }
  }

  void close() {
    if (closed.isCompleted) return;
    timer?.cancel();
    stopWatching?.call();
    stopWatching = null;
    patches.clear();
    closed.complete();
  }
}

/// Combines the native request with this host activation. Revocation is
/// synchronous for CAS checks and asynchronous for suspended owner work.
final class _CardScriptRequestLease {
  _CardScriptRequestLease(this._native, this._activationCurrent)
    : _lifetime = _native.deadline.difference(DateTime.now()) {
    _timer = Timer(_lifetime.isNegative ? Duration.zero : _lifetime, revoke);
    // finished request and its host without waiting for the document to end.
    void Function()? notify = revoke;
    _detach = () => notify = null;
    unawaited(
      _native.revoked.then<void>(
        (_) => notify?.call(),
        onError: (Object _) {
          notify?.call();
        },
      ),
    );
  }

  final ChatCardScriptRequestContext _native;
  final bool Function() _activationCurrent;
  final Duration _lifetime;
  final _age = Stopwatch()..start();
  final _revoked = Completer<void>();
  late final Timer _timer;
  late final void Function() _detach;
  bool _ended = false;

  Future<void> get revoked => _revoked.future;

  bool isCurrent() {
    if (_ended) return false;
    try {
      if (_age.elapsed < _lifetime &&
          DateTime.now().isBefore(_native.deadline) &&
          _native.isCurrent() &&
          _activationCurrent() &&
          !_ended) {
        return true;
      }
    } on Object {
      // A failing trusted lease check cannot authorize effects.
    }
    revoke();
    return false;
  }

  void revoke() {
    if (_ended) return;
    finish();
    _revoked.complete();
  }

  void finish() {
    _ended = true;
    _timer.cancel();
    _detach();
  }
}
