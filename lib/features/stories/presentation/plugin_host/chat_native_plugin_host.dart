// 协调真实聊天会话的原生插件租约、变量、提示与槽位，并转交表格功能。
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/data/services/persona_avatar_store.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/data/services/preset_companion_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/smart_import/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/character_resource_adoption.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_preparer.dart';
import 'package:nyx/features/smart_import/data/services/import_coordinator.dart';
import 'package:nyx/features/smart_import/data/services/plugin_import_payload_decoder.dart';
import 'package:nyx/features/library/data/services/character_portrait_validator.dart';
import 'package:nyx/features/library/data/services/nyx_character_import.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_file_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_shared_document_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_file_repository.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_manager.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_downloader.dart';
import 'package:nyx/features/plugins/data/services/http_plugin_network_transport.dart';
import 'package:nyx/features/plugins/bridge/nyx_plugin_script_bridge.dart'
    show
        NyxPluginButtonPorts,
        NyxPluginMacroRegistrationPorts,
        NyxPluginMessagePaginationPorts;
import 'package:nyx/features/plugins/domain/services/plugin_network_transport.dart';
import 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_version.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_prompt_injection_ledger.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_order_projection.dart';
import 'package:nyx/features/library/data/services/native_character_resources.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/presentation/services/table_plugin_service.dart';

import 'package:nyx/features/stories/data/services/chat_export_document.dart';
import 'package:nyx/features/stories/data/services/chat_import_draft_codec.dart';
import 'package:nyx/features/stories/domain/models/chat_import_draft.dart';
import 'package:nyx/features/stories/data/services/chat_worldbook_settings_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/services/session_variable_writer.dart';
import 'package:nyx/features/stories/domain/services/plugin_conversation_mutation.dart';
import 'package:nyx/features/stories/domain/services/chat_rule_evaluation.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_settings_token.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_plugin_resource_service.dart';

part 'chat_native_plugin_card_runtime.dart';
part 'chat_native_plugin_conversation.dart';
part 'chat_native_plugin_helpers.dart';
part 'chat_native_plugin_imports.dart';
part 'chat_native_plugin_messages.dart';
part 'chat_native_plugin_reply_processors.dart';
part 'chat_native_plugin_resources_personas.dart';
part 'chat_native_plugin_shared_documents.dart';
part 'chat_native_plugin_characters.dart';
part 'chat_native_plugin_controls.dart';
part 'chat_native_plugin_interactions.dart';
part 'chat_native_plugin_packages_files.dart';
part 'chat_native_plugin_queries.dart';
part 'chat_native_plugin_variables.dart';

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
    this.explicitPermissions,
  });

  final NyxPluginRelease release;
  final bool Function() isDocumentCurrent;
  final Future<List<int>> Function(String path) readAsset;
  final Object owner;
  final Set<String>? explicitPermissions;
}

/// 按应用注入的目录或入口启动插件，业务端口不构造或识别具体插件。
final class ChatNativePluginHost
    implements
        NyxPluginHostPorts,
        NyxPluginActionContextPorts,
        NyxPluginTableReviewPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginMessageVariablePorts,
        NyxPluginChatVariableMutationPort,
        NyxPluginScopedVariableMutationPort,
        NyxPluginVariableTransactionPorts,
        NyxPluginConversationPorts,
        NyxPluginSharedDocumentPorts,
        NyxPluginConversationRevisionPorts,
        NyxPluginConversationHistoryPorts,
        NyxPluginExtendedChatPorts,
        NyxPluginChatSendPorts,
        NyxPluginTurnPorts,
        NyxPluginTokenPorts,
        NyxPluginPromptPorts,
        NyxPluginPromptLedgerPorts,
        NyxPluginRawGenerationPorts,
        NyxPluginDetailedGenerationPorts,
        NyxPluginSessionGenerationPorts,
        NyxPluginInteractionPorts,
        NyxPluginResourcePorts,
        NyxPluginResourceAvailabilityPorts,
        NyxPluginResourceDocumentPorts,
        NyxPluginResourceCollectionPorts,
        NyxPluginResourceSelectionPorts,
        NyxPluginRegexSelectionPorts,
        NyxPluginCharacterReadPorts,
        NyxPluginPersonaPorts,
        NyxPluginCharacterPorts,
        NyxPluginCharacterDocumentPorts,
        NyxPluginCharacterDocumentRevisionPorts,
        NyxPluginCharacterPresentationPorts,
        NyxPluginModelPorts,
        NyxPluginDisplayPorts,
        NyxPluginDisplayOperationPorts,
        NyxPluginImportPorts,
        NyxPluginScriptPorts,
        NyxPluginScriptMetadataPorts,
        NyxPluginModelCatalogPorts,
        NyxPluginResourceBindingPorts,
        NyxPluginUserFilePorts,
        NyxPluginPackagePorts,
        NyxPluginButtonPorts,
        NyxPluginMacroRegistrationPorts,
        NyxPluginMessagePaginationPorts {
  ChatNativePluginHost({
    required this.model,
    required this.sessionId,
    required PluginSessionStateRepository states,
    required this._tables,
    required this._context,
    required this._isCurrent,
    this.packages,
    this.characters,
    required this.connections,
    this.display,
    this.regexMatcher,
    this.scriptPorts,
    this.sharedDocuments = const LocalPluginSharedDocumentRepository(),
    NyxPluginConversationScopePorts? conversationScopes,
    NyxPluginConversationScopePorts Function(ChatNativePluginHost host)?
    conversationScopeOwnerFactory,
    PluginFileRepository? userFiles,
    DownloadPluginPackage? packageDownload,
    List<ChatNativePluginRegistration> plugins = const [],
    bool includeBuiltinCatalog = false,
    BuiltinNativePluginCatalog? builtinCatalog,
    PluginNetworkTransport? networkTransport,
    this.interactionService,
    PersonaAvatarStore? personaAvatars,
  }) : plugins = List.unmodifiable(plugins),
       _personaAvatars = personaAvatars ?? const PersonaAvatarStore(),
       _userFiles = userFiles ?? LocalPluginFileRepository.instance,
       _states = states,
       _packageDownload = packageDownload ?? downloadPluginPackage,
       _networkTransport =
           networkTransport ?? const HttpPluginNetworkTransport(),
       _session = model.currentSession {
    if (_session == null || model.sessionId != sessionId) {
      throw StateError('原生插件需要真实的当前会话');
    }
    final registrations = [
      if (includeBuiltinCatalog)
        ...builtinRegistrations(catalog: builtinCatalog),
      ...plugins,
    ];
    for (final registration in registrations) {
      final id = registration.release.manifest.id;
      if (_registrations.containsKey(id)) {
        throw ArgumentError('原生插件 ID 重复：$id');
      }
      _registrations[id] = registration;
    }
    this.conversationScopes =
        conversationScopes ?? conversationScopeOwnerFactory?.call(this);
    registry = NyxPluginRuntimeRegistry(
      sessionId: sessionId,
      eventBus: eventBus,
      stateRepository: states,
      ports: this,
      startPlugin: (release, host) {
        final registration = _registrationFor(release.manifest.id);
        if (registration == null) throw StateError('插件入口已撤销');
        NyxPluginMacroRegistrationPorts.bind(host, this);
        NyxPluginButtonPorts.bind(host, this);
        NyxPluginMessagePaginationPorts.bind(host, this);
        unawaited(
          host.revoked.then((_) {
            _revokeMacros(host);
            _revokeButtons(host);
          }),
        );
        return registration.start(release, host);
      },
    );
    _accepted = model.acceptedTurnSerial;
    _completed = model.completedReplySerial;
    _editedSerial = model.editedMessageEvent?.serial ?? 0;
    _deletedSerial = model.deletedMessageEvent?.serial ?? 0;
    _cancelledSerial = model.cancelledGenerationEvent?.serial ?? 0;
    _regeneratedSerial = model.regeneratedReplyEvent?.serial ?? 0;
    _observedSessionRevision = model.currentSession!.revision;
    _observedBusy = model.busy;
    _observedVariableContentRevision = model.variableContentRevision;
    _snapshotSelectedSwipes();
    model.addListener(_onChatChanged);
    // 真实资源 owner 的变更通过普通插件事件公开，兼容插件无需旁路订阅仓库。
    _resourceCatalogChanges = model.resources?.changes.listen(
      (_) => _publishResourceChange(),
      onError: (Object _) => _publishResourceChange(),
      onDone: _publishResourceChange,
    );
    _sharedDocumentChanges = sharedDocuments.changes.listen((_) {
      if (isCurrent) eventBus.publish('variables.changed', sessionId, const {});
    });
  }

  /// 从应用注入的目录构造入口；没有目录时返回空集合，不隐式加载具体插件。
  /// 显式传给 plugins 时关闭自动登记，保留稳定 release 与目录校验入口。
  /// [enabledIds] 为空值时取注入目录的全部条目。
  static List<ChatNativePluginRegistration> builtinRegistrations({
    BuiltinNativePluginCatalog? catalog,
    Set<String>? enabledIds,
  }) {
    final builtins = catalog ?? BuiltinNativePluginCatalog();
    return List.unmodifiable([
      for (final entry in builtins.entries)
        if (enabledIds == null || enabledIds.contains(entry.id))
          ChatNativePluginRegistration(
            release: entry.release,
            start: builtins.startPlugin,
          ),
    ]);
  }

  static const maxDraftLength = 100000;

  @override
  bool get resourceOwnerAvailable => model.resources != null && isCurrent;

  @override
  bool get personaOwnerAvailable =>
      model.personaRepository != null && isCurrent;

  @override
  bool get characterOwnerAvailable => characters != null && isCurrent;

  @override
  bool get characterDocumentsAvailable =>
      characters is CharacterDocumentRepository && isCurrent;

  @override
  bool get characterPresentationAvailable =>
      characters is CharacterNativeBlueprintRepository && isCurrent;

  @override
  bool get scriptOwnerAvailable => scriptPorts != null && isCurrent;

  final PersonaAvatarStore _personaAvatars;
  final PluginSessionStateRepository _states;
  static const _cardScriptPausedKey = 'nyx.card_script.paused';

  /// 读取当前会话原生卡脚本的持久化暂停状态；读失败按未暂停处理。
  Future<bool> readCardScriptPaused({
    required String pluginId,
    required String digest,
  }) async {
    if (!isCurrent) return false;
    try {
      final scope = PluginStateScope(
        sessionId: sessionId,
        pluginId: pluginId,
        digest: digest,
      );
      return await _states.get(scope, _cardScriptPausedKey) == '1';
    } on Object {
      return false;
    }
  }

  /// 持久化当前会话原生卡脚本的开关状态，应用重启后保持用户的关闭选择。
  Future<void> writeCardScriptPaused({
    required String pluginId,
    required String digest,
    required bool paused,
  }) async {
    if (!isCurrent) return;
    try {
      final scope = PluginStateScope(
        sessionId: sessionId,
        pluginId: pluginId,
        digest: digest,
      );
      if (paused) {
        await _states.set(
          scope,
          _cardScriptPausedKey,
          '1',
          isCurrent: () => isCurrent,
        );
      } else {
        await _states.delete(
          scope,
          _cardScriptPausedKey,
          isCurrent: () => isCurrent,
        );
      }
    } on Object {
      // 持久化失败不影响当前会话内的即时开关状态。
    }
  }

  final DownloadPluginPackage _packageDownload;
  late final PluginPackageManager _packageManager = PluginPackageManager(
    packages as PluginInstallationRepository,
    _states,
    _packageDownload,
  );

  @override
  bool get packageManagementAvailable => _hostPackageManagementAvailable;

  @override
  Future<List<Map<String, Object?>>> listPluginPackages(NyxPluginAccess access) =>
      _hostListPluginPackages(access);

  @override
  Future<Map<String, Object?>> installPluginPackage(
    NyxPluginAccess access,
    String url, {
    String? expectedId,
  }) => _hostInstallPluginPackage(access, url, expectedId: expectedId);

  @override
  Future<Map<String, Object?>> updatePluginPackage(
    NyxPluginAccess access,
    String id, {
    required bool reinstall,
  }) => _hostUpdatePluginPackage(access, id, reinstall: reinstall);

  @override
  Future<bool> removePluginPackage(NyxPluginAccess access, String id) =>
      _hostRemovePluginPackage(access, id);

  final PluginFileRepository _userFiles;

  @override
  bool get userFilesAvailable => _hostUserFilesAvailable;

  @override
  Future<Map<String, Object?>?> readUserFile(NyxPluginAccess access, String path) =>
      _hostReadUserFile(access, path);

  @override
  Future<Map<String, Object?>> writeUserFile(
    NyxPluginAccess access,
    String path,
    List<int> bytes, {
    required String mimeType,
  }) => _hostWriteUserFile(access, path, bytes, mimeType: mimeType);

  @override
  Future<bool> deleteUserFile(NyxPluginAccess access, String path) =>
      _hostDeleteUserFile(access, path);

  final ChatViewModel model;
  final String sessionId;
  final PluginPackageRepository? packages;
  final PluginNetworkTransport _networkTransport;
  final PluginInteractionService? interactionService;

  /// 提供原生卡 `card.native`；未传时取应用依赖中的角色仓库，
  /// 两者都没有或不支持读取蓝图时插件回落到会话变量配置。
  final CharacterRepository? characters;
  final ModelConnectionRepository connections;
  final ChatDisplayText? display;
  final RegexMatcher? regexMatcher;

  @override
  bool canImportRaw(NyxPluginImportKind kind) =>
      isCurrent &&
      switch (kind) {
        NyxPluginImportKind.character => characters != null,
        NyxPluginImportKind.chat => model.guardedChatImportAvailable,
        NyxPluginImportKind.preset ||
        NyxPluginImportKind.worldbook ||
        NyxPluginImportKind.regex => model.resources != null,
      };

  @override
  Future<Map<String, Object?>> importRaw(
    NyxPluginAccess access,
    String name,
    List<int> bytes, {
    required NyxPluginImportKind kind,
    required NyxResourceScope scope,
    String? mimeType,
  }) {
    _require(access, 'imports.write');
    return importPluginRaw(
      access,
      name,
      bytes,
      kind: kind,
      scope: scope,
      mimeType: mimeType,
    );
  }

  @override
  bool get displayFormattingAvailable => isCurrent && regexMatcher != null;

  @override
  bool get displayRefreshAvailable => isCurrent;

  @override
  Future<String> formatDisplayedText(
    NyxPluginAccess access,
    String text, {
    required String source,
    required String destination,
    num? depth,
    String? characterName,
  }) {
    _require(access, 'chat.read');
    return formatPluginDisplayedText(
      access,
      text,
      source: source,
      destination: destination,
      depth: depth,
      characterName: characterName,
    );
  }

  @override
  Future<Map<String, Object?>> refreshDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) async {
    _check(access);
    final session = model.currentSession!;
    final token = model.captureSettings();
    final messages = session.messageStream.messages;
    if (messageIndex < 0 ||
        messageIndex >= 4096 ||
        messageIndex >= messages.length) {
      throw RangeError('messageIndex');
    }
    if (token == null) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    final messageId = messages[messageIndex].id;
    void check() {
      _check(access);
      if (!model.isSettingsCurrent(token) ||
          !identical(model.currentSession, session) ||
          messageIndex >= session.messageStream.messages.length ||
          session.messageStream.messages[messageIndex].id != messageId) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    if (display?.canProject ?? false) {
      try {
        final result = await refreshPluginDisplayedMessage(
          access,
          messageIndex,
        );
        check();
        return result;
      } on UnsupportedError {
        check();
      }
    }
    check();
    model.invalidateNativePluginInputs();
    final result = await readDisplayedMessage(access, messageIndex);
    check();
    return {...result, 'refreshed': true};
  }

  /// 应用注入的脚本格式 owner；通用宿主不解析任何第三方脚本树结构。
  final NyxPluginScriptPorts? scriptPorts;
  final LocalPluginSharedDocumentRepository sharedDocuments;

  @override
  Future<List<Map<String, Object?>>> listSharedDocuments(
    NyxPluginAccess access,
    String namespace,
  ) {
    _require(access, 'resources.read');
    return listPluginSharedDocuments(access, namespace);
  }

  @override
  Future<Map<String, Object?>> replaceSharedDocument(
    NyxPluginAccess access, {
    required String namespace,
    required String id,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    int? expectedSessionRevision,
  }) {
    _require(access, 'resources.write');
    return replacePluginSharedDocument(
      access,
      namespace: namespace,
      id: id,
      expectedRevision: expectedRevision,
      operationId: operationId,
      requestDigest: requestDigest,
      values: values,
      expectedSessionRevision: expectedSessionRevision,
    );
  }

  /// 可选的隔离变量 owner；不把缺失的 preset/script/extension 作用域伪装成 chat。
  late final NyxPluginConversationScopePorts? conversationScopes;
  Object? _cardPluginConfigs;
  final List<ChatNativePluginRegistration> plugins;
  final TableRepository? Function() _tables;
  final BuildContext Function() _context;
  final bool Function() _isCurrent;
  final Object? _session;
  final eventBus = NyxEventBus();
  late final NyxPluginRuntimeRegistry registry;
  final _registrations = <String, ChatNativePluginRegistration>{};
  final _scriptRegistrations = <String, ChatNativePluginRegistration>{};
  final _scriptBindings = <String, ChatNativePluginScriptBinding>{};
  final _scriptContexts = <String, NyxPluginHostContext>{};
  final _scriptButtons = <String, List<Map<String, Object?>>>{};
  final _buttonBindings =
      <
        String,
        ({
          NyxPluginHostContext owner,
          bool Function() isDocumentCurrent,
          Future<void> Function(String name) onPress,
        })
      >{};
  final _scriptButtonChanges = StreamController<void>.broadcast();
  final _registeredMacros = <String, String>{};
  final _macroBindings =
      <
        String,
        ({
          NyxPluginHostContext owner,
          String callbackId,
          int registrationId,
          bool Function() isCurrent,
        })
      >{};
  static final _macroName = RegExp(r'^[A-Za-z0-9_]{1,64}$');
  int _macroRegistrationSequence = 0;
  Future<void> _registrationTail = Future<void>.value();
  final _closeRoutes = <void Function()>{};
  final _sessionVariableWriter = const SessionVariableWriter();
  @override
  late final PluginPromptInjectionLedger promptInjectionLedger =
      PluginPromptInjectionLedger(sessionId: sessionId);
  final _promptLeases = <NyxPluginAccess>{};
  ({NyxPluginTurnContext context, Object token, bool Function() isCurrent})?
  _promptTurn;
  late final _tableService = TablePluginService(
    sessionId: sessionId,
    repository: _tables,
    isCurrent: () => isCurrent,
    onChanged: (data) => eventBus.publish('tables.changed', sessionId, data),
  );
  Future<void>? _starting;
  StreamSubscription<void>? _resourceCatalogChanges;
  StreamSubscription<void>? _sharedDocumentChanges;

  void _publishResourceChange() {
    if (isCurrent) eventBus.publish('resources.changed', sessionId, const {});
  }

  bool _disposed = false;
  _ChatNativeGenerationLease? _generationLease;
  int _accepted = 0;
  int _completed = 0;
  int _editedSerial = 0;
  int _deletedSerial = 0;
  int _cancelledSerial = 0;
  int _regeneratedSerial = 0;
  int _observedSessionRevision = 0;
  bool _observedBusy = false;
  int _observedVariableContentRevision = 0;
  ChatMessageStream? _observedSwipeStream;
  final _selectedSwipes = <String, ({int index, int count, String? turnId})>{};

  bool get isCurrent =>
      !_disposed &&
      _isCurrent() &&
      identical(model.currentSession, _session) &&
      model.sessionId == sessionId &&
      model.captureSettings() != null;

  NyxPluginTurnContext? get currentPromptTurn {
    final turn = _promptTurn;
    return isCurrent && turn != null && turn.isCurrent() ? turn.context : null;
  }

  VoidCallback beginPromptTurn(
    NyxPluginTurnContext context, {
    required bool Function() isRequestCurrent,
  }) {
    if (!isCurrent || !isRequestCurrent()) return () {};
    final token = Object();
    _promptTurn = (context: context, token: token, isCurrent: isRequestCurrent);
    return () {
      if (identical(_promptTurn?.token, token)) _promptTurn = null;
    };
  }

  @override
  Future<NyxPluginTurnContext?> readTurnContext(NyxPluginAccess access) async {
    _require(access, 'chat.read');
    return currentPromptTurn;
  }

  @override
  Future<int> countPluginTokens(NyxPluginAccess access, String text) async {
    _require(access, 'chat.read');
    return countTokens(text);
  }

  int countTokens(String text) =>
      const EstimatedTextTokenCounter().count(text).value;

  /// 页面在确有会话与状态仓库时才调用；不会为展示用聊天创建存储或计时器。
  Future<void> start() => _starting ??= Future<void>.microtask(() async {
    if (!isCurrent) return;
    final bindWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    await _bindCardPluginConfigs();
    if (bindWatch != null) {
      nyxPerfTrace('pluginHost.bindCardPluginConfigs', {
        'ms': bindWatch.elapsedMilliseconds,
      });
    }
    if (!isCurrent) return;
    final reconcileWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    await _reconcileRegistrations();
    if (reconcileWatch != null) {
      nyxPerfTrace('pluginHost.initialReconcile', {
        'ms': reconcileWatch.elapsedMilliseconds,
      });
    }
  });

  ChatNativePluginRegistration? _registrationFor(String id) =>
      _scriptRegistrations[id] ?? _registrations[id];

  Future<void> _reconcileRegistrations() {
    final queuedAt = nyxPerfTraceEnabled
        ? DateTime.now().microsecondsSinceEpoch
        : null;
    final operation = _registrationTail.then((_) async {
      if (!isCurrent) return;
      if (queuedAt != null) {
        nyxPerfTrace('pluginHost.reconcileQueueWait', {
          'ms': (DateTime.now().microsecondsSinceEpoch - queuedAt) ~/ 1000,
        });
      }
      final releases = _runnableRegistrations();
      final registryWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
      await registry.reconcile(releases);
      if (registryWatch != null) {
        nyxPerfTrace('pluginHost.reconcileRegistryWait', {
          'ms': registryWatch.elapsedMilliseconds,
          'plugins': releases.length,
        });
      }
    });
    _registrationTail = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  List<NyxPluginRelease> _runnableRegistrations() => runnableReleases([
    ..._registrations.values.map((item) => item.release),
    for (final binding in _scriptBindings.values)
      if (binding.isDocumentCurrent()) binding.release,
  ]);

  Set<String> get runnablePluginIds =>
      _runnableRegistrations().map((release) => release.manifest.id).toSet();

  /// 在文档开始运行前登记全部已启用脚本，依赖不受首个 SDK 调用顺序影响。
  void registerScript(ChatNativePluginScriptBinding binding) {
    final id = binding.release.manifest.id;
    if (!isCurrent ||
        !binding.isDocumentCurrent() ||
        _registrations.containsKey(id)) {
      throw StateError('脚本宿主不可用或插件 ID 已被占用');
    }
    if (identical(_scriptBindings[id]?.owner, binding.owner) &&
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
    _scriptBindings[id] = binding;
  }

  /// 可安装脚本与原生卡共用当前聊天注册表；文档撤销时立即释放其 SDK 租约。
  Future<NyxPluginHostContext> attachScript({
    required NyxPluginRelease release,
    required bool Function() isDocumentCurrent,
    required Future<List<int>> Function(String path) readAsset,
    required Object owner,
    Set<String>? explicitPermissions,
  }) async {
    await start();
    final id = release.manifest.id;
    registerScript(
      ChatNativePluginScriptBinding(
        release: release,
        isDocumentCurrent: isDocumentCurrent,
        readAsset: readAsset,
        owner: owner,
        explicitPermissions: explicitPermissions,
      ),
    );
    await _reconcileRegistrations();
    final context = _scriptContexts[id];
    if (!isCurrent ||
        !isDocumentCurrent() ||
        !identical(_scriptBindings[id]?.owner, owner) ||
        context == null ||
        !context.isCurrent) {
      // 不缓存失败结果，也不丢弃仍有效的依赖声明；依赖恢复后可再次协调。
      throw StateError('脚本文档已撤销或依赖未启用');
    }
    return context;
  }

  /// 同步撤销能力，不等待注册表队列或 WebView 的异步销毁回执。
  void detachScript(String id, {Object? owner}) {
    if (owner != null && !identical(_scriptBindings[id]?.owner, owner)) return;
    if (_scriptRegistrations.remove(id) == null) return;
    _scriptBindings.remove(id);
    final context = _scriptContexts.remove(id);
    if (context != null) _revokeButtons(context);
    registry.revoke(id);
    _pruneMacros();
  }

  Stream<void> get scriptButtonChanges => _scriptButtonChanges.stream;

  Map<String, List<Map<String, Object?>>> get scriptButtons {
    if (!isCurrent) return const {};
    _pruneButtons();
    return Map.unmodifiable({
      for (final entry in _scriptButtons.entries)
        if (identical(
          registry.contextFor(entry.key),
          _buttonBindings[entry.key]?.owner,
        ))
          entry.key: entry.value,
    });
  }

  @override
  void setButtons(
    NyxPluginHostContext plugin,
    List<Map<String, Object?>> buttons, {
    required bool Function() isDocumentCurrent,
    required Future<void> Function(String name) onPress,
  }) => _hostSetButtons(
    plugin,
    buttons,
    isDocumentCurrent: isDocumentCurrent,
    onPress: onPress,
  );

  @override
  List<Map<String, Object?>> listButtons(NyxPluginHostContext plugin) =>
      _hostListButtons(plugin);

  @override
  Future<void> pressButton(NyxPluginHostContext plugin, String name) =>
      _hostPressButton(plugin, name);

  @override
  int registerMacro(
    NyxPluginHostContext plugin,
    String name,
    String value, {
    required bool Function() isRegistrationCurrent,
  }) => _hostRegisterMacro(
    plugin,
    name,
    value,
    isRegistrationCurrent: isRegistrationCurrent,
  );

  @override
  bool unregisterMacro(
    NyxPluginHostContext plugin,
    String name, {
    int? registrationId,
  }) => _hostUnregisterMacro(plugin, name, registrationId: registrationId);

  @override
  Map<String, String> listMacros(NyxPluginHostContext plugin) =>
      _hostListMacros(plugin);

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
    dependencyAllowed: (release, dependency) => acceptsPluginDependencyVersion(
      dependency.manifest.version,
      release.manifest.contributions.dependencies[dependency.manifest.id]!,
    ),
  );

  void _check(NyxPluginAccess access) {
    access.checkCurrent();
    final registration = _registrationFor(access.pluginId);
    if (!isCurrent ||
        !access.isCurrent ||
        access.sessionId != sessionId ||
        registration?.release.digest != access.digest ||
        (_scriptBindings[access.pluginId]?.isDocumentCurrent() == false)) {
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

  /// 插件按“完全信任”运行：只校验会话租约与挂载一致性。
  /// 能力清单用于展示与审计，不做强制拦截。
  void _require(NyxPluginAccess access, String _) {
    _check(access);
  }

  TablePluginContext _tableContext(NyxPluginAccess access) =>
      TablePluginContext(
        checkCurrent: () => _check(access),
        require: (permission) => _require(access, permission),
        captureSession: () {
          final session = model.currentSession!;
          return TablePluginSession(
            readSnapshot: () => (
              sessionId: session.id,
              revision: session.revision,
              messages: [
                for (final message in session.messageStream.messages)
                  TablePluginMessageSnapshot(
                    selected: (
                      messageId: message.id,
                      swipeIndex: message.swipeId,
                      candidateValue: message.mes,
                    ),
                    role: message.role.value,
                    hidden: message.hidden,
                    candidates: message.swipes,
                    candidateIds: message.candidateIds,
                  ),
              ],
            ),
            canManage: () => model.canManageSession(sessionId),
            captureLease: () {
              final token = model.captureSettings();
              if (token == null) return null;
              return () =>
                  isCurrent &&
                  access.isCurrent &&
                  model.isSettingsCurrent(token);
            },
          );
        },
        context: _context,
        present: <T>(Route<T> route) => _present<T>(access, route),
      );

  void _onChatChanged() => _onChatChangedImpl();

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
  Future<List<Map<String, Object?>>> listCharacters(NyxPluginAccess access) =>
      _hostListCharacters(access);

  @override
  Future<Map<String, Object?>> getCharacter(
    NyxPluginAccess access,
    String idOrName,
  ) => _hostGetCharacter(access, idOrName);

  @override
  Future<Map<String, Object?>> createCharacter(
    NyxPluginAccess access,
    String name,
    Map<String, Object?> character,
  ) => _hostCreateCharacter(access, name, character);

  @override
  Future<Map<String, Object?>> updateCharacter(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> character,
  ) => _hostUpdateCharacter(access, idOrName, character);

  @override
  Future<bool> deleteCharacter(
    NyxPluginAccess access,
    String idOrName, {
    bool deleteChats = false,
  }) => _hostDeleteCharacter(access, idOrName, deleteChats: deleteChats);

  @override
  Future<Map<String, Object?>> importCharacter(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  ) => _hostImportCharacter(access, name, bytes);

  @override
  Future<NyxPluginCharacterDocument?> readCharacterDocument(
    NyxPluginAccess access,
    String idOrName,
  ) => _hostReadCharacterDocument(access, idOrName);

  @override
  Future<Map<String, Object?>> readCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision, {
    List<String>? fields,
  }) => _hostReadCharacterDocumentVersioned(
    access,
    idOrName,
    revision,
    fields: fields,
  );

  @override
  Future<Map<String, Object?>> readCharacterPresentation(
    NyxPluginAccess access,
  ) => _hostReadCharacterPresentation(access);

  @override
  Future<Map<String, Object?>> replaceCharacterDocument(
    NyxPluginAccess access,
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    Uint8List? portrait,
  }) => _hostReplaceCharacterDocument(
    access,
    characterId,
    content,
    expected: expected,
    portrait: portrait,
  );

  @override
  Future<List<String>> listModels(
    NyxPluginAccess access, {
    required String baseUrl,
    required String apiKey,
  }) => _hostListModels(access, baseUrl: baseUrl, apiKey: apiKey);

  @override
  Future<Map<String, Object?>> readDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) => _hostReadDisplayedMessage(access, messageIndex);

  @override
  Future<Map<String, Object?>> readScript(
    NyxPluginAccess access,
    String scriptId,
  ) => _hostReadScript(access, scriptId);

  @override
  Future<Map<String, Object?>> replaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  ) => _hostReplaceScriptTrees(access, scriptId, trees);

  @override
  Future<Map<String, Object?>> replaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  ) => _hostReplaceScriptInfo(access, scriptId, info);

  @override
  Future<List<Map<String, Object?>>> listModelProviders(
    NyxPluginAccess access,
  ) => _hostListModelProviders(access);

  @override
  int readConversationRevision(NyxPluginAccess access) =>
      _hostReadConversationRevision(access);

  @override
  Future<Map<String, Object?>> readConversation(NyxPluginAccess access) =>
      _hostReadConversation(access);

  @override
  Future<Map<String, Object?>> commitConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) => _hostCommitConversation(
    access,
    expectedRevision: expectedRevision,
    operationId: operationId,
    change: change,
  );

  @override
  Future<Map<String, Object?>> readConversationHistory(
    NyxPluginAccess access,
    String sessionId,
  ) => _hostReadConversationHistory(access, sessionId);

  @override
  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    int limit = 20,
  }) => _hostReadMessages(access, limit: limit);

  @override
  Future<List<NyxPluginMessage>> readMessagePage(
    NyxPluginHostContext plugin, {
    int offset = 0,
    required int limit,
  }) => _hostReadMessagePage(plugin, offset: offset, limit: limit);

  @override
  Future<void> setDraft(NyxPluginAccess access, String text) =>
      _hostSetDraft(access, text);

  @override
  Future<bool> sendMessage(NyxPluginAccess access, String text) =>
      _hostSendMessage(access, text);

  @override
  Future<PluginPopupResult> showPluginPopup(
    NyxPluginAccess access,
    PluginPopupRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) => _hostShowPluginPopup(
    access,
    request,
    requestCurrent: requestCurrent,
    cancelled: cancelled,
  );

  @override
  Future<String> showPluginNotice(
    NyxPluginAccess access,
    PluginNoticeRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) => _hostShowPluginNotice(
    access,
    request,
    requestCurrent: requestCurrent,
    cancelled: cancelled,
  );

  @override
  Future<void> clearPluginNotices(NyxPluginAccess access, {String? id}) =>
      _hostClearPluginNotices(access, id: id);

  @override
  Future<TableDocument?> tableSnapshot(NyxPluginAccess access, String table) =>
      _hostTableSnapshot(access, table);

  @override
  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  ) => _hostReadTable(access, table);

  @override
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) => _hostReplaceTable(access, table, rows);

  @override
  Future<void> openTables(NyxPluginAccess access) => _hostOpenTables(access);

  @override
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) => _hostReviewTableDraft(access, draft);

  @override
  Future<String?> generate(NyxPluginAccess access, String prompt) =>
      _hostGenerate(access, prompt);

  @override
  Future<String?> requestSession(
    NyxPluginAccess access,
    String prompt, {
    int? maxChatHistory,
  }) => _hostRequestSession(access, prompt, maxChatHistory: maxChatHistory);

  @override
  Future<List<int>> readAsset(NyxPluginAccess access, String relativePath) =>
      _hostReadAsset(access, relativePath);

  @override
  Future<Object?> readVariable(NyxPluginAccess access, String key) =>
      _hostReadVariable(access, key);

  @override
  Future<void> writeVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) => _hostWriteVariable(access, key, value);

  @override
  Future<NyxPluginVariableTransaction> captureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) => _hostCaptureVariableTransaction(access, scope);

  @override
  Future<void> mutateChatVariables(
    NyxPluginAccess access,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) => _hostMutateChatVariables(
    access,
    mutate,
    isTransactionCurrent: isTransactionCurrent,
  );

  @override
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) => _hostReadScope(access, scope);

  @override
  Future<Map<String, Object?>> readMessageVariables(
    NyxPluginAccess access,
    String messageId, {
    int? swipeIndex,
  }) => _hostReadMessageVariables(access, messageId, swipeIndex: swipeIndex);

  @override
  Future<void> replaceMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> values, {
    int? swipeIndex,
  }) => _hostReplaceMessageVariables(
    access,
    messageId,
    values,
    swipeIndex: swipeIndex,
  );

  @override
  Future<void> mutateMessageVariables(
    NyxPluginAccess access,
    String messageId,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    int? swipeIndex,
  }) => _hostMutateMessageVariables(
    access,
    messageId,
    mutate,
    swipeIndex: swipeIndex,
  );

  @override
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) => _hostReplaceScope(access, scope, values);

  @override
  Future<void> mutateScopeVariables(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    bool Function()? isTransactionCurrent,
  }) => _hostMutateScopeVariables(
    access,
    scope,
    mutate,
    isTransactionCurrent: isTransactionCurrent,
  );

  @override
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) => _hostInjectPrompt(access, injection);

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) =>
      _hostUninjectPrompt(access, key);

  List<NyxPromptInjection> activePromptInjections({
    bool includeEphemeral = true,
  }) => _hostActivePromptInjections(includeEphemeral: includeEphemeral);

  @override
  Future<NyxPluginMessage> insertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  }) => _hostInsertMessage(access, message, beforeIndex: beforeIndex);

  @override
  Future<NyxPluginMessage> updateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  ) => _hostUpdateMessage(access, messageId, message);

  @override
  Future<void> deleteMessage(NyxPluginAccess access, String messageId) =>
      _hostDeleteMessage(access, messageId);

  @override
  Future<void> setMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  ) => _hostSetMessageHidden(access, messageId, hidden);

  @override
  Future<void> selectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  ) => _hostSelectSwipe(access, messageId, swipeIndex);

  @override
  Future<void> addSwipe(
    NyxPluginAccess access,
    String messageId,
    String text,
  ) => _hostAddSwipe(access, messageId, text);

  @override
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _hostRequestRaw(access, request);

  @override
  Future<NyxGenerationResult?> requestRawDetailed(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _hostRequestRawDetailed(access, request);

  @override
  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _hostStreamRaw(access, request);

  late final _resourceService = ChatPluginResourceService(
    model: model,
    checkCurrent: _check,
  );

  @override
  Future<Map<String, Object?>> readResourceCatalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) => _hostReadResourceCatalog(access, scope);

  @override
  Future<List<Map<String, Object?>>> listResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) => _hostListResourceDocuments(access, kind, scope);

  @override
  Future<NyxPluginResourceDocument?> readResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
  ) => _hostReadResourceDocument(access, kind, id, scope);

  @override
  Future<List<NyxPluginResourceDocument?>> readResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<String> ids,
    NyxResourceScope scope,
  ) => _hostReadResourceDocuments(access, kind, ids, scope);

  @override
  Future<NyxPluginResourceDocument> createResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) => _hostCreateResourceDocument(
    access,
    kind,
    content,
    scope,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<NyxPluginResourceDocument> updateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
    void Function(int committedSessionRevision)? onCommitted,
  }) => _hostUpdateResourceDocument(
    access,
    kind,
    id,
    content,
    scope,
    expectedRevision: expectedRevision,
    expectedCatalogRevision: expectedCatalogRevision,
    onCommitted: onCommitted,
  );

  @override
  Future<void> deleteResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) => _hostDeleteResourceDocument(
    access,
    kind,
    id,
    scope,
    expectedRevision: expectedRevision,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<Map<String, Object?>> readResourceSelection(NyxPluginAccess access) =>
      _hostReadResourceSelection(access);

  @override
  Future<void> updateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) => _hostUpdateResourceSelection(
    access,
    overrides,
    expectedSessionRevision: expectedSessionRevision,
  );

  Map<String, Object?> readWorldbookSettings(NyxPluginAccess access) =>
      _hostReadWorldbookSettings(access);

  Future<void> setWorldbookSettings(
    NyxPluginAccess access,
    Map<String, Object?> settings, {
    required int expectedSessionRevision,
  }) => _hostSetWorldbookSettings(
    access,
    settings,
    expectedSessionRevision: expectedSessionRevision,
  );

  @override
  Future<int> setDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  }) => _hostSetDefaultPreset(
    access,
    id,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<Map<String, Object?>> readResourceBindings(NyxPluginAccess access) =>
      _hostReadResourceBindings(access);

  @override
  Future<int> setGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  }) => _hostSetGlobalResourceBindings(
    access,
    ids,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<int> setCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  }) => _hostSetCharacterResourceBindings(
    access,
    characterId,
    primaryId,
    additionalIds,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<Map<String, Object?>> replaceResourceCollection(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<Map<String, Object?>> items,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) => _hostReplaceResourceCollection(
    access,
    kind,
    items,
    scope,
    expectedCatalogRevision: expectedCatalogRevision,
  );

  @override
  Future<NyxPluginResourceDocument?> readCurrentPreset(
    NyxPluginAccess access,
  ) => _hostReadCurrentPreset(access);

  @override
  Future<Map<String, Object?>?> readCurrentPersona(NyxPluginAccess access) =>
      _hostReadCurrentPersona(access);

  @override
  Future<Map<String, Object?>> readPersonaCatalog(NyxPluginAccess access) =>
      _hostReadPersonaCatalog(access);

  @override
  Future<List<Map<String, Object?>>> listPersonas(
    NyxPluginAccess access,
    NyxPersonaScope scope,
  ) => _hostListPersonas(access, scope);

  @override
  Future<Map<String, Object?>?> getPersona(
    NyxPluginAccess access,
    String idOrName, {
    required NyxPersonaScope scope,
  }) => _hostGetPersona(access, idOrName, scope: scope);

  @override
  Future<Map<String, Object?>> createPersona(
    NyxPluginAccess access,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) => _hostCreatePersona(access, raw, expectedRevision: expectedRevision);

  @override
  Future<Map<String, Object?>> updatePersona(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> raw, {
    int? expectedRevision,
  }) => _hostUpdatePersona(
    access,
    idOrName,
    raw,
    expectedRevision: expectedRevision,
  );

  @override
  Future<bool> deletePersona(
    NyxPluginAccess access,
    String idOrName, {
    int? expectedRevision,
  }) =>
      _hostDeletePersona(access, idOrName, expectedRevision: expectedRevision);

  @override
  Future<Map<String, Object?>?> setDefaultPersona(
    NyxPluginAccess access,
    String? idOrName, {
    int? expectedRevision,
  }) => _hostSetDefaultPersona(
    access,
    idOrName,
    expectedRevision: expectedRevision,
  );

  @override
  Future<Map<String, Object?>?> setSessionPersona(
    NyxPluginAccess access,
    String? idOrName,
  ) => _hostSetSessionPersona(access, idOrName);

  @override
  Future<String> importPersonaAvatar(NyxPluginAccess access, Uint8List bytes) =>
      _hostImportPersonaAvatar(access, bytes);

  @override
  Future<Map<String, Object?>?> readCurrentModel(NyxPluginAccess access) =>
      _hostReadCurrentModel(access);

  @override
  Future<Map<String, Object?>> readCurrentCharacter(NyxPluginAccess access) =>
      _hostReadCurrentCharacter(access);

  @override
  Future<Map<String, Object?>> readRegexRules(NyxPluginAccess access) =>
      _hostReadRegexRules(access);

  Future<void> replaceRegexRules(
    NyxPluginAccess access,
    List<Map<String, Object?>> rules, {
    required int expectedRevision,
  }) =>
      _hostReplaceRegexRules(access, rules, expectedRevision: expectedRevision);

  @override
  Future<NyxPluginResourceSnapshot> readResources(NyxPluginAccess access) =>
      _hostReadResources(access);

  @override
  Future<void> requestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  ) => _hostRequestResourceOverrides(access, overrides);

  Future<bool> runExporter(NyxExporter exporter) => _hostRunExporter(exporter);

  _ChatNativeCardRuntimeAttachment? _cardRuntimeAttachment;

  bool get cardRuntimeHandlesWorldbooks => _hostCardRuntimeHandlesWorldbooks;

  bool get cardRuntimeHandlesRegex => _hostCardRuntimeHandlesRegex;

  List<String> get debugActivePluginIds => _hostDebugActivePluginIds;

  NyxCardTextRewriter? get cardRuntimeTextRewriter =>
      _hostCardRuntimeTextRewriter;

  Future<String?> attachCardRuntime(NyxCardRuntimeRequest request) =>
      _hostAttachCardRuntime(request);

  Future<List<String>> activePromptContributions() =>
      _hostActivePromptContributions();

  void consumeEphemeralPrompts(List<NyxPromptInjection> used) =>
      _hostConsumeEphemeralPrompts(used);

  Map<String, Object?> activeVariables() => _hostActiveVariables();

  @override
  Future<String?> readPrompt(NyxPluginAccess access, String key) =>
      _hostReadPrompt(access, key);

  @override
  Future<void> setPrompt(NyxPluginAccess access, String key, String? text) =>
      _hostSetPrompt(access, key, text);

  @override
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) => _hostSendNetwork(access, request);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _promptTurn = null;
    model.removeListener(_onChatChanged);
    unawaited(_resourceCatalogChanges?.cancel());
    _resourceCatalogChanges = null;
    unawaited(_sharedDocumentChanges?.cancel());
    _sharedDocumentChanges = null;
    final hadInputs = promptInjectionLedger.clear();
    _promptLeases.clear();
    if (hadInputs) model.invalidateNativePluginInputs();
    registry.dispose();
    _registeredMacros.clear();
    _macroBindings.clear();
    _scriptRegistrations.clear();
    _scriptBindings.clear();
    _scriptContexts.clear();
    _scriptButtons.clear();
    _buttonBindings.clear();
    unawaited(_scriptButtonChanges.close());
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
    _tableService.dispose();
    eventBus.dispose();
  }
}
