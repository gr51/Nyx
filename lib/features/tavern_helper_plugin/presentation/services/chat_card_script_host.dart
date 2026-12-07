// 将获准的角色卡脚本连接到当前会话，按真实消息候选归属校验并持久化有界写入。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/stories/data/services/chat_import_draft_codec.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_document_transfer.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_document_downloads.dart';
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
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart'
    show RegexMacroMode, RegexPlacement, RegexScope, RegexScriptType;
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_character_script_owner.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_public_resource_owner.dart';
import 'package:nyx/features/plugins/data/services/nyx_plugin_resource_mapper.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show
        NyxPluginHostContext,
        NyxPluginResources,
        NyxResourceScope,
        NyxResourceKind,
        NyxPluginResourceSelectionApi,
        NyxPluginResourceBindings,
        NyxPluginUserFiles,
        NyxPluginCharacterDocumentAccess,
        NyxPluginModelCatalog,
        NyxPromptInjection,
        NyxPromptPosition;
import 'package:nyx/features/plugins/domain/services/plugin_interaction_service.dart';
import 'package:nyx/features/tavern_helper_plugin/domain/tavern_helper_plugin_ids.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_host_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_rpc_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/kernel_regex_formatter.dart';
import 'package:nyx/features/chat_resources/data/services/isolate_regex_matcher.dart';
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
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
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
part 'chat_card_script_compatibility.dart';
part 'chat_card_script_management.dart';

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
    this.nyx,
    this.nyxContext,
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
    this.modelConnectionRepository,
    this.display,
    this.eventTransport,
    this.eventEpoch,
    this.prepareTimeout = const Duration(seconds: 5),
  }) : _injectedWriteMessageVariables = writeMessageVariables,
       _session = chat.currentSession,
       _token = chat.captureSettings();

  final ChatCardSessionHost chat;
  final NyxPluginHostContext? nyx;
  List<Map<String, Object?>>? _packageCatalog;
  List<Map<String, Object?>>? _modelProviders;
  NyxPluginResources? get _publicResources => _nyx?.resources;
  ResourceCatalogRepository get _publicResourceOwner =>
      TavernPublicResourceOwner(
        _publicResources ?? (throw StateError('公共资源能力不可用')),
      );
  ResourceCatalogRepository get _publicSessionResourceOwner =>
      TavernPublicResourceOwner(
        _publicResources ?? (throw StateError('公共资源能力不可用')),
        scope: NyxResourceScope.session,
      );
  final NyxPluginHostContext? Function()? nyxContext;
  NyxPluginHostContext? get _nyx => nyxContext?.call() ?? nyx;
  TavernCharacterScripts get _characterScripts {
    final api = _nyx;
    if (api == null) throw StateError('unavailable');
    return TavernCharacterScripts(api.characters.documents);
  }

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
  final ModelConnectionRepository? modelConnectionRepository;
  final ChatDisplayText? display;
  final ChatCardEventTransport? eventTransport;
  final int? eventEpoch;
  final Duration prepareTimeout;
  late final KernelRegexFormatter _regexFormatter = KernelRegexFormatter(
    resources: _publicSessionResourceOwner,
    matcher: IsolateRegexMatcher(),
    ruleIds: () => _session?.resources.regexRuleIds ?? const [],
    macros: () => _session?.macros ?? MacroContext(charName: ''),
    isCurrent: _current,
    selection: () => _session?.resources ?? ChatResourceSelection.empty(),
  );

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
    'character.catalog': characters != null ? 'partial' : false,
    'character.create': characters != null ? 'partial' : false,
    'character.createOrReplace': characters != null ? 'partial' : false,
    'character.delete': characters != null ? 'partial' : false,
    'character.update': characters != null ? 'partial' : false,
    'character.import': characters != null ? 'partial' : false,
    'chat.import': 'partial',
    'preset.import':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'worldbook.import':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    for (final method in ['script.info', 'script.name', 'script.trees'])
      method: _nyx?.capabilities['characters.documents.read'] == true
          ? 'partial'
          : false,
    'script.trees.replace': _nyx?.capabilities['characters.documents.replace'] == true
        ? 'partial'
        : false,
    'script.trees.update': _nyx?.capabilities['characters.documents.replace'] == true
        ? 'partial'
        : false,
    'file.read': _nyx?.capabilities['files.read'] == true,
    'file.write': _nyx?.capabilities['files.write'] == true,
    'file.delete': _nyx?.capabilities['files.delete'] == true,
    'script.info.replace': _nyx?.capabilities['characters.documents.replace'] == true,
    'preset.proxy.names': _nyx?.capabilities['models.providers'] == true,
    for (final action in [
      'catalog',
      'install',
      'uninstall',
      'reinstall',
      'update',
    ])
      'extension.$action': _nyx?.capabilities['packages.manage'] == true
          ? 'partial'
          : false,
    'version.frontend.update': _nyx?.capabilities['packages.manage'] == true
        ? 'partial'
        : false,
    'version.helper.update': _nyx?.capabilities['packages.manage'] == true
        ? 'partial'
        : false,
    for (final action in [
      'character.replace',
      'character.rebind',
      'global.rebind',
    ])
      'worldbook.$action': _nyx?.capabilities['resources.bindings'] == true,
    'message.displayed': 'partial',
    'model.list': modelConnectionRepository != null ? 'partial' : false,
    'macro.like.register': true,
    'macro.like.unregister': true,
    'persona.get': _nyx?.capabilities['personas.current'] == true
        ? 'partial'
        : false,
    'persona.catalog': _nyx?.capabilities['personas.catalog'] == true
        ? 'partial'
        : false,
    'persona.create': _nyx?.capabilities['personas.create'] == true
        ? 'partial'
        : false,
    'persona.createOrReplace': _nyx?.capabilities['personas.update'] == true
        ? 'partial'
        : false,
    'persona.update': _nyx?.capabilities['personas.update'] == true
        ? 'partial'
        : false,
    'persona.delete': _nyx?.capabilities['personas.delete'] == true
        ? 'partial'
        : false,
    'persona.default.set': _nyx?.capabilities['personas.setDefault'] == true
        ? 'partial'
        : false,
    'preset.get': _nyx?.capabilities['resources.catalog'] == true
        ? 'partial'
        : false,
    'preset.catalog': _nyx?.capabilities['resources.catalog'] == true
        ? 'partial'
        : false,
    'preset.create':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'preset.createOrReplace':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'preset.update':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'preset.delete':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'preset.default.set':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'preset.session.set': _token != null ? 'partial' : false,
    'preset.session.merge': _token != null ? 'partial' : false,
    'session.resources': true,
    'resource.document': _token != null ? 'partial' : false,
    'settings.session.sampling': 'partial',
    for (final name in ['get', 'entries', 'character'])
      'resource.worldbook.$name':
          _nyx?.capabilities['resources.catalog'] == true ? 'partial' : false,
    'resource.worldbook.document':
        _nyx?.capabilities['resources.catalog'] == true ? 'partial' : false,
    'resource.worldbook.settings': 'partial',
    'resource.worldbook.settings.set': 'partial',
    'regex.format':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? true
        : false,
    'regex.read':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? true
        : false,
    'regex.replace':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    'regex.import':
        _nyx?.capabilities['resources.catalog'] == true && _token != null
        ? 'partial'
        : false,
    // Field writes require the existing explicit write grant and confirmation;
    // transport staging adds no global resource permission.
    'resource.worldbook.replace':
        _nyx?.capabilities['resources.catalog'] == true &&
            _token != null &&
            confirmWorldbookReplace != null
        ? 'partial'
        : false,
    'resource.worldbook.globalNames':
        _nyx?.capabilities['resources.catalog'] == true ? 'partial' : false,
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
  StreamSubscription<Object?>? _resourceChanges;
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
    final api = _nyx;
    if (api == null) return;
    final repository = _publicSessionResourceOwner;
    final selection = session.resources;
    bool scopeCurrent() =>
        _current() &&
        !_worldbooksInvalidated &&
        identical(session.resources, selection);
    _worldbookScopeCurrent = scopeCurrent;
    var pending = true;
    try {
      _resourceChanges = api.events
          .subscribe('resources.changed')
          .listen(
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
        characterId: session.promptCharacter.id,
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
      'global': reader.getGlobalWorldbookNames(),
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
    final repository = _publicSessionResourceOwner;
    if (confirm == null || token == null || session == null) {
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
          publishSession: (value, checkCurrent) => _publishResourceSelection(
            value,
            expectedRevision: sessionRevision,
            checkCurrent: () {
              checkCurrent();
              _check(current);
            },
          ),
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
      Future<Object?> dispatchOperation() async {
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
        return work;
      }

      final api = _nyx;
      // 兼容请求的文档/源消息租约进入公共 SDK，最终持久化点继续读取同一取消条件。
      final guardedWork = api == null
          ? dispatchOperation()
          : api.runWithRequestCurrent(
              () => mutatesSource ? lease.isCurrent() : sourceCurrent(),
              dispatchOperation,
            );
      // Keep the real work Future attached to the native budget. The native
      // registry settles the RPC on cancellation without releasing work slots
      // occupied by uncancellable approval or persistence awaits.
      final result = await guardedWork;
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

  Future<Object?> _setSessionPreset(
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    _keys(params, const {'id', 'mode'});
    final session = _session;
    final token = _token;
    final id = params['id'];
    final mode = params['mode'];
    if (session == null ||
        token == null ||
        (id != null && id is! String) ||
        mode is! String ||
        !const {'inherit', 'none', 'selected'}.contains(mode)) {
      throw StateError('invalid');
    }
    final expectedRevision = session.revision;
    final selection = session.resources;
    final presetMode = switch (mode) {
      'inherit' => ChatPresetMode.inherit,
      'none' => ChatPresetMode.none,
      _ => ChatPresetMode.selected,
    };
    if ((presetMode == ChatPresetMode.selected) != (id != null)) {
      throw StateError('invalid');
    }
    final api = _publicResources;
    final repository = _publicSessionResourceOwner;
    if (api == null) throw StateError('unavailable');
    if (presetMode == ChatPresetMode.selected) {
      final catalog = await repository.load();
      if (!catalog.presets.any((preset) => preset.id == id)) {
        throw StateError('unavailable');
      }
    }
    _check(requestCurrent);
    if (session.resources != selection) throw StateError('stale');
    await api.setSelection({
      'presetMode': mode,
      'presetId': id,
    }, expectedSessionRevision: expectedRevision);
    _check(requestCurrent);
    return {'applied': true, 'revision': session.revision};
  }

  Future<Object?> _mergeSessionPreset(
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    _keys(params, const {'id', 'preset'});
    final id = params['id'];
    final raw = params['preset'];
    final session = _session;
    final token = _token;
    final repository = _publicSessionResourceOwner;
    if (id is! String ||
        raw is! Map<String, Object?> ||
        session == null ||
        token == null) {
      throw StateError('invalid');
    }
    final expectedRevision = session.revision;
    final selection = session.resources;
    final shared = await repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(requestCurrent);
    if (session.resources != selection) throw StateError('stale');
    final effective = selection.effectiveCatalog(shared);
    final current = effective.presets
        .where((item) => item.id == id)
        .singleOrNull;
    if (current == null) throw StateError('unavailable');
    final mergedDto = _mergePresetDto(
      TavernResourceDtoMapper.preset(
        current,
        ownerId: session.promptCharacter.id,
      ),
      raw,
    );
    final Preset merged;
    try {
      merged = TavernResourceDtoMapper.fromPresetDto(
        mergedDto,
        id: current.id,
        fallbackName: current.name,
        revision: current.revision,
        fallback: current,
        ownerId: session.promptCharacter.id,
      );
    } on FormatException {
      throw StateError('invalid');
    }
    final previousRevision = selection.bodyOverrides?.revision ?? 0;
    final nextRevision =
        (previousRevision > effective.revision
            ? previousRevision
            : effective.revision) +
        1;
    if (nextRevision > ResourceCatalogLimits.revision) {
      throw StateError('limit');
    }
    final stored = merged.copyWith(revision: nextRevision);
    final nextBodies = ResourceCatalogSnapshot(
      revision: nextRevision,
      presets: [
        for (final preset
            in selection.bodyOverrides?.presets ?? const <Preset>[])
          if (preset.id != id) preset,
        stored,
      ],
      worldbooks: selection.bodyOverrides?.worldbooks ?? const [],
      regexRules: selection.bodyOverrides?.regexRules ?? const [],
      quickPhrases: selection.bodyOverrides?.quickPhrases ?? const [],
    );
    _check(requestCurrent);
    if (session.resources != selection) throw StateError('stale');
    await _publishResourceSelection(
      selection.withBodies(nextBodies),
      expectedRevision: expectedRevision,
      checkCurrent: () => _check(requestCurrent),
    );
    return TavernResourceDtoMapper.preset(
      stored,
      ownerId: session.promptCharacter.id,
    );
  }

  Map<String, Object?> _mergePresetDto(
    Map<String, Object?> current,
    Map<String, Object?> patch,
  ) {
    if (!patch.keys.every(
      const {'name', 'settings', 'prompts', 'prompts_unused'}.contains,
    )) {
      throw StateError('unsupported');
    }
    final result = Map<String, Object?>.of(current);
    if (patch.containsKey('name')) result['name'] = patch['name'];
    if (patch.containsKey('prompts')) result['prompts'] = patch['prompts'];
    if (patch.containsKey('prompts_unused')) {
      result['prompts_unused'] = patch['prompts_unused'];
    }
    if (patch.containsKey('settings')) {
      final currentSettings =
          current['settings'] as Map<String, Object?>? ?? const {};
      final patchSettings = patch['settings'];
      if (patchSettings is! Map<String, Object?> ||
          !patchSettings.keys.every(
            const {
              'max_context',
              'max_completion_tokens',
              'temperature',
              'top_p',
              'frequency_penalty',
              'presence_penalty',
              'repetition_penalty',
              'min_p',
              'top_k',
              'seed',
              'stop',
              'stopping_strings',
              'squash_system_messages',
            }.contains,
          )) {
        throw StateError('unsupported');
      }
      result['settings'] = {...currentSettings, ...patchSettings};
    }
    return result;
  }

  Future<Object?> _mutatePreset(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    final repository = _publicResourceOwner;
    final api = _publicResources;
    final token = _token;
    final session = _session;
    if (api == null || token == null || session == null) {
      throw StateError('unavailable');
    }
    _keys(params, const {'name', 'id', 'preset', 'expectedRevision'});
    final expected = params['expectedRevision'];
    if (expected is! int || expected < 0) throw StateError('invalid');
    _check(requestCurrent);
    final selection = session.resources;
    final snapshot = await repository.load();
    _check(requestCurrent);
    if (session.resources != selection || snapshot.revision != expected) {
      throw StateError('stale');
    }
    final rawId = params['id'];
    final rawName = params['name'];
    final presets = snapshot.presets;
    final matches = presets.where(
      (preset) =>
          (rawId is String && preset.id == rawId) ||
          (rawName is String && preset.name == rawName),
    );
    if (matches.length > 1) throw StateError('conflict');
    final original = matches.singleOrNull;
    if (method == 'preset.default.set') {
      _keys(params, const {'id', 'expectedRevision'});
      if (rawId != null && rawId is! String) throw StateError('invalid');
      if (rawId != null && !presets.any((preset) => preset.id == rawId)) {
        throw StateError('unavailable');
      }
      final revision = await api.setDefaultPreset(
        rawId as String?,
        expectedCatalogRevision: expected,
      );
      _check(requestCurrent);
      return {'revision': revision};
    }
    if (method == 'preset.delete') {
      if (original == null) {
        return {'deleted': false, 'revision': snapshot.revision};
      }
      final saved = await repository.deleteGuarded(
        original,
        expectedRevision: expected,
        checkCurrent: () => _check(requestCurrent),
      );
      return {'deleted': true, 'revision': saved.revision};
    }
    final raw = params['preset'];
    if (raw is! Map<String, Object?>) throw StateError('invalid');
    final id = original?.id ?? newOpaqueId();
    final Preset updated;
    try {
      updated = TavernResourceDtoMapper.fromPresetDto(
        raw,
        id: id,
        fallbackName: rawName is String ? rawName : original?.name ?? '',
        revision: original?.revision ?? 0,
        fallback: original,
        ownerId: session.promptCharacter.id,
      );
    } on FormatException {
      throw StateError('invalid');
    }
    if (method == 'preset.create' && original != null) {
      return {'created': false, 'revision': snapshot.revision};
    }
    if (method == 'preset.update' && original == null) {
      throw StateError('unavailable');
    }
    if (method == 'preset.createOrReplace' && original != null) {
      final saved = await repository.updateGuarded(
        updated,
        expectedRevision: expected,
        checkCurrent: () => _check(requestCurrent),
      );
      return {
        'created': false,
        'revision': saved.revision,
        'preset': TavernResourceDtoMapper.preset(
          updated,
          ownerId: session.promptCharacter.id,
        ),
      };
    }
    final saved = original == null
        ? await repository.addGuarded(
            updated,
            expectedRevision: expected,
            checkCurrent: () => _check(requestCurrent),
          )
        : await repository.updateGuarded(
            updated,
            expectedRevision: expected,
            checkCurrent: () => _check(requestCurrent),
          );
    return {
      'created': original == null,
      'revision': saved.revision,
      'preset': TavernResourceDtoMapper.preset(
        updated,
        ownerId: session.promptCharacter.id,
      ),
    };
  }

  Future<Object?> _mutatePersona(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    final nyx = _nyx;
    if (nyx == null) throw StateError('unavailable');
    _check(requestCurrent);
    final catalog = await nyx.personas.catalog();
    final revision = catalog['revision'];
    if (revision is! int) throw StateError('unavailable');
    final suppliedRevision = params['expectedRevision'];
    if (suppliedRevision != null && suppliedRevision != revision) {
      throw StateError('stale');
    }
    final expectedRevision = suppliedRevision as int? ?? revision;
    final items = catalog['items'];
    if (items is! List) throw StateError('unavailable');
    final library = PersonaLibrary(
      revision: revision,
      defaultPersonaId: catalog['defaultPersonaId'] as String?,
      personas: [
        for (final item in items)
          if (item is Map<String, Object?>) _personaFromSdkDto(item),
      ],
    );
    final source = params['name'];
    if (method == 'persona.default.set') {
      _keys(params, const {'name', 'expectedRevision'});
      if (source != null && source is! String) throw StateError('invalid');
      final target = source == null
          ? null
          : _resolvePersonaOrNull(library, source as String);
      if (source != null && target == null) throw StateError('unavailable');
      final value = await nyx.personas.setDefault(
        target?.id,
        expectedRevision: expectedRevision,
      );
      _check(requestCurrent);
      return {
        'revision': revision + 1,
        'persona': ?(value == null ? null : _personaToTavernDto(value)),
      };
    }
    if (source is! String ||
        source.isEmpty ||
        source.length > PersonaLimits.name) {
      throw StateError('invalid');
    }
    final existing = _resolvePersonaOrNull(library, source);
    if (method == 'persona.delete') {
      _keys(params, const {'name', 'expectedRevision'});
      if (existing == null) {
        return {'deleted': false, 'revision': revision};
      }
      final deleted = await nyx.personas.delete(
        existing.id,
        expectedRevision: expectedRevision,
      );
      _check(requestCurrent);
      return {'deleted': deleted, 'revision': revision + 1};
    }
    _keys(params, const {'name', 'persona', 'expectedRevision'});
    final raw = params['persona'];
    if (raw is! Map<String, Object?>) throw StateError('invalid');
    final id = existing?.id ?? newOpaqueId();
    final persona = _personaFromDto(raw, id: id, fallback: existing);
    if (method == 'persona.create' && existing != null) {
      return {'created': false, 'revision': revision};
    }
    if (method == 'persona.update' && existing == null) {
      throw StateError('unavailable');
    }
    final payload = _personaToSdkDto(
      persona,
      isDefault: raw['is_default'] == true,
    );
    final Map<String, Object?> savedPersona;
    if (method == 'persona.update' ||
        method == 'persona.createOrReplace' && existing != null) {
      savedPersona = await nyx.personas.update(
        existing!.id,
        payload,
        isDefault: raw['is_default'] == true,
        expectedRevision: expectedRevision,
      );
    } else {
      savedPersona = await nyx.personas.create(
        payload,
        isDefault: raw['is_default'] == true || library.personas.isEmpty,
        expectedRevision: expectedRevision,
      );
    }
    _check(requestCurrent);
    return {
      'created': existing == null,
      'revision': revision + 1,
      'persona': _personaToTavernDto(savedPersona),
    };
  }

  Persona _personaFromSdkDto(Map<String, Object?> value) {
    final id = value['id'];
    final name = value['name'];
    final description = value['description'];
    final placement = value['placement'];
    final role = value['role'];
    final depth = value['depth'];
    if (id is! String ||
        name is! String ||
        description is! String ||
        placement is! String ||
        role is! String ||
        depth is! int) {
      throw StateError('unavailable');
    }
    return _personaFromDto({
      'name': name,
      'description': description,
      'position': switch (placement) {
        'inPrompt' => 0,
        'atDepth' => 4,
        'none' => 9,
        _ => -1,
      },
      'depth': depth,
      'role': switch (role) {
        'system' => 0,
        'user' => 1,
        'assistant' => 2,
        _ => -1,
      },
      'avatar_id': value['avatarId'],
    }, id: id);
  }

  Map<String, Object?> _personaToSdkDto(
    Persona persona, {
    bool isDefault = false,
  }) => {
    'name': persona.name,
    'description': persona.description,
    'placement': persona.placement.name,
    'depth': persona.depth,
    'role': persona.role.name,
    'avatarId': persona.avatarId,
    'isDefault': isDefault,
  };

  Map<String, Object?> _personaToTavernDto(Map<String, Object?> value) => {
    'id': value['id'],
    'avatar_id': value['avatarId'],
    'name': value['name'],
    'description': value['description'],
    'position': switch (value['placement']) {
      'inPrompt' => 0,
      'atDepth' => 4,
      'none' => 9,
      _ => 0,
    },
    'depth': value['depth'],
    'role': switch (value['role']) {
      'system' => 0,
      'user' => 1,
      'assistant' => 2,
      _ => 0,
    },
    'is_default': value['isDefault'] == true,
  };

  Persona? _resolvePersonaOrNull(PersonaLibrary library, String key) {
    final matches = library.personas.where(
      (persona) =>
          persona.id == key || persona.avatarId == key || persona.name == key,
    );
    if (matches.length > 1) throw StateError('conflict');
    return matches.singleOrNull;
  }

  Persona _personaFromDto(
    Map<String, Object?> value, {
    required String id,
    Persona? fallback,
  }) {
    _keys(value, const {
      'id',
      'avatar_id',
      'name',
      'description',
      'position',
      'depth',
      'role',
      'is_default',
    });
    final name = value['name'] ?? fallback?.name;
    final description = value['description'] ?? fallback?.description ?? '';
    final position =
        value['position'] ??
        switch (fallback?.placement) {
          PersonaPlacement.inPrompt => 0,
          PersonaPlacement.atDepth => 4,
          PersonaPlacement.none => 9,
          null => 0,
        };
    final depth = value['depth'] ?? fallback?.depth ?? Persona.defaultDepth;
    final roleValue =
        value['role'] ??
        switch (fallback?.role) {
          PromptRole.system => 0,
          PromptRole.user => 1,
          PromptRole.assistant => 2,
          null => 0,
        };
    if (name is! String ||
        description is! String ||
        position is! int ||
        depth is! int ||
        roleValue is! int) {
      throw StateError('invalid');
    }
    final role = switch (roleValue) {
      0 => PromptRole.system,
      1 => PromptRole.user,
      2 => PromptRole.assistant,
      _ => throw StateError('invalid'),
    };
    final placement = switch (position) {
      0 => PersonaPlacement.inPrompt,
      4 => PersonaPlacement.atDepth,
      9 => PersonaPlacement.none,
      _ => throw StateError('invalid'),
    };
    final avatarId = value['avatar_id'] ?? fallback?.avatarId;
    if (avatarId != null && avatarId is! String) throw StateError('invalid');
    final persona = Persona(
      id: id,
      name: name,
      description: description,
      placement: placement,
      depth: depth,
      role: role,
      avatarId: avatarId as String?,
    );
    try {
      if (!PersonaLimits.valid(persona)) throw StateError('invalid');
    } on PersonaException {
      throw StateError('invalid');
    }
    return persona;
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
      case 'chat.history':
        _keys(params, const {});
        return {
          'items': [
            for (final item in chat.sessions.where(
              (value) => value.character.id == _session.character.id,
            ))
              {
                'file_name': '${item.id}.jsonl',
                'ch_name': item.character.name,
                'character_name': item.character.name,
                'avatar_url': '${item.character.id}.png',
                'date': item.updatedAt.toIso8601String(),
                'title': item.customTitle ?? item.id,
              },
          ],
        };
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
      case 'regex.format':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        return _regexFormatter.dispatch(
          'regex.format',
          params,
          lease: TavernWriteLease(isCurrent: requestCurrent),
        );
      case 'regex.read':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        return _readTavernRegexes(_safe(params), requestCurrent);
      case 'regex.replace':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        return _replaceTavernRegexes(_safe(params), requestCurrent);
      case 'regex.import':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        return _importTavernRegex(_safe(params), requestCurrent);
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
      case 'character.catalog':
        _keys(params, const {});
        return {
          'items': [
            for (final item
                in chat.sessions.map((session) => session.character).followedBy(
                  [_session.character],
                ))
              {'id': item.id, 'name': item.name},
          ],
        };
      case 'file.read':
      case 'file.write':
      case 'file.delete':
      case 'extension.catalog':
      case 'extension.install':
      case 'extension.uninstall':
      case 'extension.reinstall':
      case 'extension.update':
      case 'script.info.replace':
      case 'worldbook.character.replace':
      case 'worldbook.character.rebind':
      case 'worldbook.global.rebind':
      case 'preset.proxy.names':
      case 'version.frontend.update':
      case 'version.helper.update':
      case 'character.create':
      case 'character.createOrReplace':
      case 'character.delete':
      case 'character.update':
      case 'character.import':
      case 'chat.import':
      case 'preset.import':
      case 'worldbook.import':
      case 'script.info':
      case 'script.name':
      case 'script.trees':
      case 'script.trees.replace':
      case 'script.trees.update':
      case 'message.displayed':
      case 'model.list':
      case 'macro.like.register':
      case 'macro.like.unregister':
        return _dispatchCompatibilityOperation(
          method,
          params,
          messageIndex: messageIndex,
          documentId: documentId,
          requestCurrent: requestCurrent,
          requestRevoked: requestRevoked ?? _neverRevoked,
          nativeLease: nativeLease,
        );
      case 'character.get':
        _keys(params, const {});
        return _currentCharacterData;
      case 'persona.catalog':
        _keys(params, const {});
        final nyx = _nyx;
        if (nyx == null) throw StateError('unavailable');
        final catalog = await nyx.personas.catalog();
        _check(requestCurrent);
        final items = catalog['items'];
        if (items is! List) throw StateError('unavailable');
        return {
          'revision': catalog['revision'],
          'defaultPersonaId': catalog['defaultPersonaId'],
          'items': [
            for (final item in items)
              if (item is Map<String, Object?>) _personaToTavernDto(item),
          ],
        };
      case 'persona.create':
      case 'persona.createOrReplace':
      case 'persona.update':
      case 'persona.delete':
      case 'persona.default.set':
        return _mutatePersona(method, params, requestCurrent);
      case 'persona.get':
        _keys(params, const {});
        final nyx = _nyx;
        if (nyx == null) throw StateError('unavailable');
        final value = await nyx.personas.current();
        _check(requestCurrent);
        if (value == null) throw StateError('unavailable');
        return _personaToTavernDto({
          ...value,
          'isDefault': value['inherited'] == true,
        });
      case 'preset.catalog':
        _keys(params, const {});
        final repository = _publicResourceOwner;
        _check(requestCurrent);
        final catalog = await repository.load();
        _check(requestCurrent);
        return {
          'revision': catalog.revision,
          'defaultPresetId': catalog.defaultPresetId,
          'items': [
            for (final preset in catalog.presets)
              TavernResourceDtoMapper.preset(
                preset,
                ownerId: _session.promptCharacter.id,
              ),
          ],
        };
      case 'preset.create':
      case 'preset.createOrReplace':
      case 'preset.update':
      case 'preset.delete':
      case 'preset.default.set':
        return _mutatePreset(method, params, requestCurrent);
      case 'preset.session.set':
        return _setSessionPreset(params, requestCurrent);
      case 'preset.session.merge':
        return _mergeSessionPreset(params, requestCurrent);
      case 'preset.get':
        _keys(params, const {});
        final resources = _publicResources;
        if (resources == null) throw StateError('unavailable');
        final document = await resources.currentPreset();
        _check(requestCurrent);
        if (document == null) throw StateError('unavailable');
        final preset = NyxPluginResourceMapper.decode(
          NyxResourceKind.preset,
          document.content,
        ) as Preset;
        return TavernResourceDtoMapper.preset(
          preset,
          ownerId: _session.promptCharacter.id,
        );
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
        final api = _nyx;
        if (api == null) throw StateError('unavailable');
        final bindings = await api.resources.bindings();
        final catalog = await api.resources.catalog(
          scope: NyxResourceScope.global,
        );
        _check(requestCurrent);
        if (bindings['catalogRevision'] != catalog['catalogRevision']) {
          throw StateError('conflict');
        }
        final ids = bindings['defaultWorldbookIds'];
        final summaries = catalog['resources'];
        if (ids is! List || summaries is! List) throw StateError('unavailable');
        return {
          'names': [
            for (final id in ids)
              summaries.whereType<Map<String, Object?>>().singleWhere(
                (item) => item['kind'] == 'worldbook' && item['id'] == id,
              )['name'],
          ],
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

  Future<Object?> _readTavernRegexes(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    final type = params['type'] ?? 'current';
    if (type != 'current') throw StateError('unavailable');
    _keys(params, const {'type', 'enableState'});
    final enableState = params['enableState'] ?? 'all';
    if (!const {'all', 'enabled', 'disabled'}.contains(enableState)) {
      throw StateError('invalid');
    }
    final session = _session!;
    final selection = session.resources;
    final repository = _publicSessionResourceOwner;
    final global = await repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(requestCurrent);
    if (session.resources != selection) throw StateError('stale');
    final catalog = selection.effectiveCatalog(global);
    final ids = selection.regexRuleIds.toSet();
    return [
      for (final rule in catalog.regexRules.where(
        (item) => ids.contains(item.id),
      ))
        if (enableState == 'all' || rule.enabled == (enableState == 'enabled'))
          {
            'id': rule.id,
            'script_name': rule.name,
            'enabled': rule.enabled,
            'find_regex': rule.pattern,
            'trim_strings': rule.trimStrings,
            'replace_string': rule.replacement,
            'source': {
              for (final placement in RegexPlacement.values)
                switch (placement) {
                  RegexPlacement.userInput => 'user_input',
                  RegexPlacement.aiOutput => 'ai_output',
                  RegexPlacement.slashCommand => 'slash_command',
                  RegexPlacement.worldInfo => 'world_info',
                  RegexPlacement.reasoning => 'reasoning',
                }: rule.placements.contains(
                  placement,
                ),
            },
            'destination': {
              'display':
                  rule.scope == RegexScope.display ||
                  rule.scope == RegexScope.displayAndPrompt,
              'prompt':
                  rule.scope == RegexScope.prompt ||
                  rule.scope == RegexScope.displayAndPrompt,
            },
            'run_on_edit': rule.runOnEdit,
            'min_depth': rule.minDepth,
            'max_depth': rule.maxDepth,
          },
    ];
  }

  Future<Object?> _replaceTavernRegexes(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    _keys(params, const {'type', 'regexes'});
    if ((params['type'] ?? 'current') != 'current') {
      throw StateError('unavailable');
    }
    final values = params['regexes'];
    if (values is! List<Object?>) throw StateError('invalid');
    final session = _session!;
    final repository = _publicSessionResourceOwner;
    final token = _token;
    if (token == null) throw StateError('unavailable');
    final expectedRevision = session.revision;
    final selection = session.resources;
    final global = await repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(requestCurrent);
    if (_session != session || session.resources != selection) {
      throw StateError('stale');
    }
    final catalog = selection.effectiveCatalog(global);
    final selected = {
      for (final rule in catalog.regexRules)
        if (selection.regexRuleIds.contains(rule.id)) rule.id: rule,
    };
    final rules = [
      for (final value in values) _decodeTavernRegex(value, existing: selected),
    ];
    final ids = <String>{};
    for (final rule in rules) {
      if (!ids.add(rule.id)) throw StateError('invalid');
      final prior = selected[rule.id];
      if (prior == null &&
          catalog
              .resources(ResourceKind.regex)
              .any((item) => item.id == rule.id)) {
        throw StateError('conflict');
      }
    }
    final next = _replaceSessionRegexBodies(catalog, selection, rules);
    await _publishResourceSelection(
      selection.withIds(ResourceKind.regex, ids).withBodies(next),
      expectedRevision: expectedRevision,
      checkCurrent: () {
        _check(requestCurrent);
        if (!identical(_session, session) || session.resources != selection) {
          throw StateError('stale');
        }
      },
    );
    _check(requestCurrent);
    return {'ok': true};
  }

  Future<Object?> _importTavernRegex(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    _keys(params, const {'name', 'regex'});
    final name = params['name'];
    final value = params['regex'];
    if (name is! String ||
        name.isEmpty ||
        name.length > ResourceCatalogLimits.name ||
        value is! Map<String, Object?>) {
      throw StateError('invalid');
    }
    final session = _session!;
    final repository = _publicSessionResourceOwner;
    final token = _token;
    if (token == null) throw StateError('unavailable');
    final expectedRevision = session.revision;
    final selection = session.resources;
    final global = await repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    _check(requestCurrent);
    if (_session != session || session.resources != selection) {
      throw StateError('stale');
    }
    final catalog = selection.effectiveCatalog(global);
    final rule = _decodeTavernRegex(
      value,
      existing: const {},
      idOverride: newOpaqueId(),
      nameOverride: name,
    );
    if (catalog
        .resources(ResourceKind.regex)
        .any((item) => item.id == rule.id)) {
      throw StateError('conflict');
    }
    final next = _replaceSessionRegexBodies(catalog, selection, [
      ...selection.regexRuleIds.map(
        (id) => catalog.regexRules.firstWhere((item) => item.id == id),
      ),
      rule,
    ]);
    await _publishResourceSelection(
      selection
          .withIds(ResourceKind.regex, [...selection.regexRuleIds, rule.id])
          .withBodies(next),
      expectedRevision: expectedRevision,
      checkCurrent: () {
        _check(requestCurrent);
        if (!identical(_session, session) || session.resources != selection) {
          throw StateError('stale');
        }
      },
    );
    _check(requestCurrent);
    return true;
  }

  RegexRule _decodeTavernRegex(
    Object? value, {
    required Map<String, RegexRule> existing,
    String? idOverride,
    String? nameOverride,
  }) {
    if (value is! Map<String, Object?>) throw StateError('invalid');
    _keys(value, const {
      'id',
      'script_name',
      'enabled',
      'find_regex',
      'trim_strings',
      'replace_string',
      'source',
      'destination',
      'run_on_edit',
      'min_depth',
      'max_depth',
    });
    final id = idOverride ?? value['id'];
    final name = nameOverride ?? value['script_name'];
    final pattern = value['find_regex'];
    final replacement = value['replace_string'];
    final enabled = value['enabled'];
    final trim = value['trim_strings'];
    final source = value['source'];
    final destination = value['destination'];
    if (id is! String ||
        !ResourceCatalogLimits.validId(id) ||
        name is! String ||
        name.isEmpty ||
        name.length > ResourceCatalogLimits.name ||
        pattern is! String ||
        replacement is! String ||
        enabled is! bool ||
        trim is! List<Object?> ||
        trim.any((item) => item is! String) ||
        source is! Map<String, Object?> ||
        destination is! Map<String, Object?>) {
      throw StateError('invalid');
    }
    _keys(source, const {
      'user_input',
      'ai_output',
      'slash_command',
      'world_info',
      'reasoning',
    });
    _keys(destination, const {'display', 'prompt'});
    final placements = <RegexPlacement>[
      if (source['user_input'] == true) RegexPlacement.userInput,
      if (source['ai_output'] == true) RegexPlacement.aiOutput,
      if (source['slash_command'] == true) RegexPlacement.slashCommand,
      if (source['world_info'] == true) RegexPlacement.worldInfo,
      if (source['reasoning'] == true) RegexPlacement.reasoning,
    ];
    if (placements.isEmpty ||
        source.values.any((item) => item is! bool) ||
        destination.values.any((item) => item is! bool)) {
      throw StateError('invalid');
    }
    final display = destination['display'] == true;
    final prompt = destination['prompt'] == true;
    if (!display && !prompt) throw StateError('invalid');
    final minDepth = value['min_depth'];
    final maxDepth = value['max_depth'];
    if ((minDepth != null && minDepth is! int) ||
        (maxDepth != null && maxDepth is! int)) {
      throw StateError('invalid');
    }
    final prior = existing[id];
    return RegexRule(
      id: id,
      name: name,
      revision: prior?.revision ?? 0,
      pattern: pattern,
      replacement: replacement,
      trimStrings: trim.cast<String>(),
      placements: placements,
      scope: display && prompt
          ? RegexScope.displayAndPrompt
          : display
          ? RegexScope.display
          : RegexScope.prompt,
      enabled: enabled,
      runOnEdit: value['run_on_edit'] is bool
          ? value['run_on_edit'] as bool
          : false,
      minDepth: minDepth as int?,
      maxDepth: maxDepth as int?,
      scriptType: RegexScriptType.global,
      macroMode: RegexMacroMode.none,
    );
  }

  ResourceCatalogSnapshot _replaceSessionRegexBodies(
    ResourceCatalogSnapshot catalog,
    ChatResourceSelection selection,
    List<RegexRule> rules,
  ) {
    final previous = selection.bodyOverrides;
    final revision =
        (catalog.revision > (previous?.revision ?? 0)
            ? catalog.revision
            : previous?.revision ?? 0) +
        1;
    if (revision > ResourceCatalogLimits.revision) throw StateError('limit');
    final ids = selection.regexRuleIds.toSet();
    final preserved = [
      ...?previous?.presets,
      ...?previous?.worldbooks,
      ...?previous?.regexRules.where((item) => !ids.contains(item.id)),
    ];
    final next = ResourceCatalogSnapshot(
      revision: revision,
      presets: preserved.whereType<Preset>().toList(),
      worldbooks: preserved.whereType<Worldbook>().toList(),
      regexRules: [
        ...preserved.whereType<RegexRule>(),
        for (final rule in rules) rule.copyWith(revision: revision),
      ],
    );
    ResourceCatalogMapper.validate(next);
    return next;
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
    final repository = _publicSessionResourceOwner;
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
