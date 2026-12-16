// 协调真实聊天会话的原生插件租约、变量、提示与槽位，并转交表格功能。
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint, kDebugMode;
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
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_json_probe.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_resource_preparer.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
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
import 'package:nyx/features/chat_resources/data/services/native_character_resources.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/presentation/services/table_plugin_service.dart';

import 'package:nyx/features/stories/data/services/chat_export_document.dart';
import 'package:nyx/features/stories/data/services/chat_import_draft_codec.dart';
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
  bool get packageManagementAvailable =>
      packages is PluginInstallationRepository && isCurrent;

  @override
  Future<List<Map<String, Object?>>> listPluginPackages(
    NyxPluginAccess access,
  ) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.list();
    _check(access);
    return result;
  }

  @override
  Future<Map<String, Object?>> installPluginPackage(
    NyxPluginAccess access,
    String url, {
    String? expectedId,
  }) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.install(
      url,
      expectedId: expectedId,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  @override
  Future<Map<String, Object?>> updatePluginPackage(
    NyxPluginAccess access,
    String id, {
    required bool reinstall,
  }) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.update(
      id,
      reinstall: reinstall,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  @override
  Future<bool> removePluginPackage(NyxPluginAccess access, String id) async {
    _check(access);
    if (!packageManagementAvailable) throw UnsupportedError('宿主未提供安装仓库');
    final result = await _packageManager.remove(
      id,
      checkCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  final PluginFileRepository _userFiles;

  @override
  bool get userFilesAvailable => isCurrent;

  @override
  Future<Map<String, Object?>?> readUserFile(
    NyxPluginAccess access,
    String path,
  ) async {
    _check(access);
    final value = await _userFiles.read(pluginId: access.pluginId, path: path);
    _check(access);
    if (value == null) return null;
    return {
      'path': value.metadata.path,
      'mimeType': value.metadata.mimeType,
      'bytes': value.bytes,
    };
  }

  @override
  Future<Map<String, Object?>> writeUserFile(
    NyxPluginAccess access,
    String path,
    List<int> bytes, {
    required String mimeType,
  }) async {
    _check(access);
    final value = await _userFiles.write(
      pluginId: access.pluginId,
      path: path,
      bytes: Uint8List.fromList(bytes),
      mimeType: mimeType,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return {
      'path': value.path,
      'mimeType': value.mimeType,
      'byteLength': value.byteLength,
    };
  }

  @override
  Future<bool> deleteUserFile(NyxPluginAccess access, String path) async {
    _check(access);
    final deleted = await _userFiles.delete(
      pluginId: access.pluginId,
      path: path,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return deleted;
  }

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
    if (kDebugMode) debugPrint('NyxImportTrace detachScript id=$id');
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
  }) {
    _checkPluginContext(plugin);
    if (!isDocumentCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    if (buttons.length > 64) throw ArgumentError('脚本按钮最多 64 个');
    final names = <String>{};
    final copy = <Map<String, Object?>>[];
    for (final button in buttons) {
      final name = button['name'];
      if (button.length != 2 || name is! String || button['visible'] is! bool) {
        throw ArgumentError('脚本按钮需要 name 和 visible');
      }
      _validateButtonName(name);
      if (!names.add(name)) throw ArgumentError('脚本按钮名称重复');
      copy.add(Map.unmodifiable({'name': name, 'visible': button['visible']}));
    }
    _scriptButtons[plugin.pluginId] = List.unmodifiable(copy);
    _buttonBindings[plugin.pluginId] = (
      owner: plugin,
      isDocumentCurrent: isDocumentCurrent,
      onPress: onPress,
    );
    _scriptButtonChanges.add(null);
  }

  @override
  List<Map<String, Object?>> listButtons(NyxPluginHostContext plugin) {
    _checkPluginContext(plugin);
    _pruneButtons();
    return identical(_buttonBindings[plugin.pluginId]?.owner, plugin)
        ? _scriptButtons[plugin.pluginId] ?? const []
        : const [];
  }

  @override
  Future<void> pressButton(NyxPluginHostContext plugin, String name) async {
    _checkPluginContext(plugin);
    _validateButtonName(name);
    _pruneButtons();
    final binding = _buttonBindings[plugin.pluginId];
    if (!identical(registry.contextFor(plugin.pluginId), plugin) ||
        binding == null ||
        !identical(binding.owner, plugin) ||
        !_scriptButtons[plugin.pluginId]!.any(
          (button) => button['name'] == name && button['visible'] == true,
        )) {
      throw StateError('脚本按钮不可用');
    }
    await binding.onPress(name);
    _checkPluginContext(plugin);
    if (!binding.isDocumentCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    eventBus.publish('buttons.pressed', sessionId, {'name': name});
  }

  void _checkPluginContext(NyxPluginHostContext plugin) {
    if (!isCurrent ||
        !plugin.isCurrent ||
        plugin.sessionId != sessionId ||
        !identical(
          _registrationFor(plugin.pluginId)?.release,
          plugin.release,
        ) ||
        (_scriptBindings[plugin.pluginId]?.isDocumentCurrent() == false)) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static void _validateButtonName(String name) {
    if (name.trim().isEmpty || name.length > 256) {
      throw ArgumentError.value(name, 'name');
    }
  }

  void _pruneButtons() {
    for (final binding in _buttonBindings.values.toList()) {
      if (!binding.owner.isCurrent || !binding.isDocumentCurrent()) {
        _revokeButtons(binding.owner);
      }
    }
  }

  void _revokeButtons(NyxPluginHostContext plugin) {
    if (!identical(_buttonBindings[plugin.pluginId]?.owner, plugin)) return;
    _buttonBindings.remove(plugin.pluginId);
    _scriptButtons.remove(plugin.pluginId);
    if (!_scriptButtonChanges.isClosed) _scriptButtonChanges.add(null);
  }

  @override
  int registerMacro(
    NyxPluginHostContext plugin,
    String name,
    String callbackId, {
    required bool Function() isRegistrationCurrent,
  }) {
    _checkMacroContext(plugin);
    _validateMacroName(name);
    if (callbackId.isEmpty || callbackId.length > 128) {
      throw ArgumentError.value(callbackId, 'callbackId');
    }
    if (!isRegistrationCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    _pruneMacros();
    final owner = _registeredMacros[name];
    if (owner != null && owner != plugin.pluginId) {
      throw StateError('宏名称已被其他插件注册');
    }
    if (owner == null && _registeredMacros.length >= 64) {
      throw ArgumentError('当前会话最多注册 64 个宏');
    }
    final registrationId = ++_macroRegistrationSequence;
    _registeredMacros[name] = plugin.pluginId;
    _macroBindings[name] = (
      owner: plugin,
      callbackId: callbackId,
      registrationId: registrationId,
      isCurrent: isRegistrationCurrent,
    );
    return registrationId;
  }

  @override
  bool unregisterMacro(
    NyxPluginHostContext plugin,
    String name, {
    int? registrationId,
  }) {
    _checkMacroContext(plugin);
    _validateMacroName(name);
    _pruneMacros();
    final binding = _macroBindings[name];
    if (binding == null ||
        !identical(binding.owner, plugin) ||
        (registrationId != null && binding.registrationId != registrationId)) {
      return false;
    }
    _macroBindings.remove(name);
    _registeredMacros.remove(name);
    return true;
  }

  @override
  Map<String, String> listMacros(NyxPluginHostContext plugin) {
    _checkMacroContext(plugin);
    _pruneMacros();
    return Map.unmodifiable(_registeredMacros);
  }

  void _checkMacroContext(NyxPluginHostContext plugin) {
    if (!isCurrent ||
        !plugin.isCurrent ||
        plugin.sessionId != sessionId ||
        _registrationFor(plugin.pluginId)?.release.digest !=
            plugin.release.digest) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static void _validateMacroName(String name) {
    if (_macroName.stringMatch(name) != name) {
      throw ArgumentError.value(name, 'name');
    }
  }

  void _pruneMacros() {
    for (final entry in _macroBindings.entries.toList()) {
      if (entry.value.owner.isCurrent && entry.value.isCurrent()) continue;
      _macroBindings.remove(entry.key);
      _registeredMacros.remove(entry.key);
    }
  }

  void _revokeMacros(NyxPluginHostContext plugin) {
    for (final entry in _macroBindings.entries.toList()) {
      if (!identical(entry.value.owner, plugin)) continue;
      _macroBindings.remove(entry.key);
      _registeredMacros.remove(entry.key);
    }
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
  Future<List<Map<String, Object?>>> listCharacters(
    NyxPluginAccess access,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    if (repository is CharacterSummaryRepository) {
      final summaries = await (repository as CharacterSummaryRepository)
          .listCardSummaries();
      _check(access);
      return List.unmodifiable([
        for (final item in summaries)
          <String, Object?>{
            'id': item.id,
            'name': item.name,
            'avatarPath': item.hasPortrait
                ? 'nyx-asset://characters/${item.id}/portrait.png'
                : null,
            'documentRevision':
                '${item.documentLength}:${item.documentModifiedMicros}',
          },
      ]);
    }
    final items = await repository.loadImported();
    final documents = repository is CharacterDocumentRepository
        ? repository as CharacterDocumentRepository
        : null;
    final rows = <Map<String, Object?>>[];
    const batchSize = 4;
    for (var start = 0; start < items.length; start += batchSize) {
      final slice = items.skip(start).take(batchSize);
      rows.addAll(
        await Future.wait(
          slice.map((item) async {
            final documentStat = documents == null
                ? null
                : await documents.readCardDocumentStat(item.id);
            return <String, Object?>{
              'id': item.id,
              'name': item.name,
              'avatarPath': item.portraitPath == null
                  ? null
                  : 'nyx-asset://characters/${item.id}/portrait.png',
              'documentRevision': documentStat == null
                  ? null
                  : '${documentStat.length}:${documentStat.modifiedMicros}',
            };
          }),
        ),
      );
    }
    _check(access);
    return List.unmodifiable(rows);
  }

  @override
  Future<Map<String, Object?>> getCharacter(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    _check(access);
    if (idOrName.isEmpty || idOrName == 'current') {
      return _resourceService.readCurrentCharacter(access);
    }
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final matches = (await repository.loadImported())
        .where((item) => item.id == idOrName || item.name == idOrName)
        .toList();
    if (matches.length != 1) throw StateError('角色不存在或名称冲突');
    _check(access);
    return {
      'id': matches.single.id,
      'name': matches.single.name,
      'avatarPath': matches.single.portraitPath == null
          ? null
          : 'nyx-asset://characters/${matches.single.id}/portrait.png',
      'description': matches.single.description,
      'personality': matches.single.personality,
      'scenario': matches.single.scenario,
      'first_messages': [
        matches.single.openingMessage,
        ...matches.single.alternateGreetings,
      ],
    };
  }

  @override
  Future<Map<String, Object?>> createCharacter(
    NyxPluginAccess access,
    String name,
    Map<String, Object?> character,
  ) {
    _require(access, 'resources.write');
    return _characterMutation(access, 'create', name, character);
  }

  @override
  Future<Map<String, Object?>> updateCharacter(
    NyxPluginAccess access,
    String idOrName,
    Map<String, Object?> character,
  ) {
    _require(access, 'resources.write');
    return _characterMutation(access, 'update', idOrName, character);
  }

  Future<Map<String, Object?>> _characterMutation(
    NyxPluginAccess access,
    String method,
    String name,
    Map<String, Object?> raw,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null || name.isEmpty || name == 'current') {
      throw StateError('角色操作不可用');
    }
    final items = await repository.loadImported();
    _check(access);
    final original = items
        .where((item) => item.id == name || item.name == name)
        .toList();
    if (original.length > 1) throw StateError('角色名称冲突');
    if (method == 'create' && original.isNotEmpty) return {'created': false};
    if (method == 'update' && original.isEmpty) throw StateError('角色不存在');
    if (method == 'create') {
      final card = CharacterCard(
        id: newOpaqueId(),
        name: name,
        description: raw['description'] as String? ?? '',
        personality: raw['personality'] as String? ?? '',
        scenario: raw['scenario'] as String? ?? '',
        openingMessage:
            (raw['first_messages'] as List?)?.firstOrNull as String? ?? '',
        tags: const [],
        format: CharacterCardFormat.nyxCard,
        source: TestCharacterSource.imported,
      );
      _check(access);
      final saved = await repository.saveCardGuarded(
        card,
        isCurrent: () {
          _check(access);
          return isCurrent;
        },
      );
      _check(access);
      return {'created': saved.added, 'id': saved.card.id};
    }
    final card = original.single;
    final next = CharacterCard(
      id: card.id,
      name: raw['name'] as String? ?? card.name,
      description: raw['description'] as String? ?? card.description,
      tags: card.tags,
      openingMessage: card.openingMessage,
      alternateGreetings: card.alternateGreetings,
      personality: raw['personality'] as String? ?? card.personality,
      scenario: raw['scenario'] as String? ?? card.scenario,
      systemPrompt: card.systemPrompt,
      postHistoryInstructions: card.postHistoryInstructions,
      messageExample: card.messageExample,
      depthPrompt: card.depthPrompt,
      creatorNotes: card.creatorNotes,
      creator: card.creator,
      characterVersion: card.characterVersion,
      format: card.format,
      source: card.source,
      hasLorebook: card.hasLorebook,
      hasEmbeddedScripts: card.hasEmbeddedScripts,
      runtimeProtocol: card.runtimeProtocol,
      declaredRuntimeProtocol: card.declaredRuntimeProtocol,
      portraitPath: card.portraitPath,
      expressionSprites: card.expressionSprites,
    );
    final saved = await repository.saveCardGuarded(
      next,
      original: card,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return {'created': false, 'id': saved.card.id, 'name': saved.card.name};
  }

  @override
  Future<bool> deleteCharacter(
    NyxPluginAccess access,
    String idOrName, {
    bool deleteChats = false,
  }) async {
    _check(access);
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final items = (await repository.loadImported())
        .where((item) => item.id == idOrName || item.name == idOrName)
        .toList();
    if (items.length > 1) throw StateError('角色名称冲突');
    if (items.isEmpty) return false;
    final targetId = items.single.id;
    final sessionIds = deleteChats
        ? [
            for (final session in model.sessions)
              if (session.character.id == targetId ||
                  session.promptCharacter.id == targetId)
                session.id,
          ]
        : const <String>[];
    if (deleteChats) {
      for (final targetSessionId in sessionIds) {
        if (targetSessionId == sessionId) {
          throw StateError('无法在当前会话执行期间删除当前会话');
        }
        if (!model.canDeleteSession(targetSessionId)) {
          throw StateError('角色关联会话当前不可删除');
        }
      }
    }
    await repository.deleteImportedGuarded(
      targetId,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    if (deleteChats) {
      for (final targetSessionId in sessionIds) {
        final deleted = await model.deleteSession(targetSessionId);
        if (!deleted) {
          throw StateError('删除角色关联会话失败');
        }
      }
    }
    return true;
  }

  @override
  Future<Map<String, Object?>> importCharacter(
    NyxPluginAccess access,
    String name,
    List<int> bytes,
  ) async {
    _check(access);
    final repository = characters;
    if (repository == null || name.isEmpty) throw StateError('角色导入不可用');
    final document = Uint8List.fromList(bytes);
    CharacterImportDraft draft;
    bool Function()? formatIsCurrent;
    try {
      draft = await compute(decodeNyxCharacterImport, document);
    } on CharacterImportException catch (error) {
      if (error.issue != CharacterImportIssue.unsupported) rethrow;
      _check(access);
      final resolved = await NyxImporterRegistry.instance.resolveWithLease(
        name,
        document,
        accepts: (result) => result.character != null,
      );
      _check(access);
      if (resolved == null) rethrow;
      draft = resolved.result.character!;
      if (draft.card.format != CharacterCardFormat.nyxCard) {
        throw const CharacterImportException(CharacterImportIssue.unsupported);
      }
      // 扩展负责转换文件协议，宿主只接收可由原生保存链处理的文档。
      decodeCharacterDocument(
        draft.sourceDocument,
        id: draft.card.id,
        nativeOnly: true,
      );
      draft = draft.withImportedResources([
        ...draft.importedResources,
        ...resolved.result.resources,
      ]);
      formatIsCurrent = resolved.isCurrent;
    }
    final draftIsCurrent = draft.importerIsCurrent;
    bool importIsCurrent() {
      _check(access);
      return formatIsCurrent?.call() != false &&
          draftIsCurrent?.call() != false;
    }

    void checkImportCurrent() {
      if (!importIsCurrent()) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    checkImportCurrent();
    draft = await prepareCharacterImportPortrait(
      draft.withImportLease(importIsCurrent),
    );
    checkImportCurrent();
    return _commitPluginCharacterImport(
      repository,
      draft,
      isCurrent: importIsCurrent,
      checkCurrent: checkImportCurrent,
    );
  }

  @override
  Future<NyxPluginCharacterDocument?> readCharacterDocument(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    _check(access);
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, idOrName);
    final bytes = await (repository as CharacterDocumentRepository)
        .readCardDocument(id);
    _check(access);
    if (bytes == null) return null;
    final content = bytes.length >= 64 * 1024
        ? await Isolate.run(() => jsonDecode(utf8.decode(bytes)))
        : jsonDecode(utf8.decode(bytes));
    _check(access);
    if (content is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    return NyxPluginCharacterDocument.decoded(
      characterId: id,
      content: content,
    );
  }

  @override
  Future<Map<String, Object?>> readCharacterDocumentVersioned(
    NyxPluginAccess access,
    String idOrName,
    String? revision, {
    List<String>? fields,
  }) async {
    _check(access);
    final total = Stopwatch()..start();
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, idOrName);
    final statWatch = Stopwatch()..start();
    final stat = await (repository as CharacterDocumentRepository)
        .readCardDocumentStat(id);
    statWatch.stop();
    _check(access);
    final token = stat == null ? null : '${stat.length}:${stat.modifiedMicros}';
    if (token != null && revision == token) {
      debugPrint(
        '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=true '
        'fields=${fields?.length ?? 0} statMs=${statWatch.elapsedMilliseconds}',
      );
      return {'unchanged': true, 'revision': token};
    }
    final requestedFields = fields == null || fields.isEmpty
        ? null
        : List<String>.unmodifiable(fields);
    if (requestedFields != null &&
        repository is CharacterProjectedDocumentRepository) {
      final readWatch = Stopwatch()..start();
      final projected =
          await (repository as CharacterProjectedDocumentRepository)
              .readCardDocumentProjection(id, requestedFields);
      readWatch.stop();
      _check(access);
      if (projected == null) {
        return {'unchanged': false, 'revision': token, 'document': null};
      }
      final document = NyxPluginCharacterDocument.decoded(
        characterId: id,
        content: projected,
      );
      total.stop();
      debugPrint(
        '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=false '
        'sidecar=true fields=${requestedFields.join(",")} '
        'statMs=${statWatch.elapsedMilliseconds} readProjectMs=${readWatch.elapsedMilliseconds} '
        'totalMs=${total.elapsedMilliseconds}',
      );
      return {
        'unchanged': false,
        'revision': token,
        'document': document.toJson(),
      };
    }
    final readWatch = Stopwatch()..start();
    final bytes = await (repository as CharacterDocumentRepository)
        .readCardDocument(id);
    readWatch.stop();
    _check(access);
    if (bytes == null) {
      return {'unchanged': false, 'revision': token, 'document': null};
    }
    final decodeWatch = Stopwatch()..start();
    final Object? decoded;
    if (bytes.length >= 64 * 1024) {
      decoded = await Isolate.run(
        () => _decodeAndProjectCharacterDocument(bytes, requestedFields),
      );
    } else {
      decoded = _decodeAndProjectCharacterDocument(bytes, requestedFields);
    }
    decodeWatch.stop();
    _check(access);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    final document = NyxPluginCharacterDocument.decoded(
      characterId: id,
      content: decoded,
    );
    total.stop();
    debugPrint(
      '[nyx-perf] readCharacterDocumentVersioned id=$id unchanged=false '
      'fields=${requestedFields?.join(",") ?? "*"} rawBytes=${bytes.length} '
      'statMs=${statWatch.elapsedMilliseconds} readMs=${readWatch.elapsedMilliseconds} '
      'decodeProjectMs=${decodeWatch.elapsedMilliseconds} totalMs=${total.elapsedMilliseconds}',
    );
    return {
      'unchanged': false,
      'revision': token,
      'document': document.toJson(),
    };
  }

  @override
  Future<Map<String, Object?>> readCharacterPresentation(
    NyxPluginAccess access,
  ) async {
    _require(access, 'chat.read');
    _conversationRequire(access, 'variables.read');
    final repository = characters;
    if (repository is! CharacterNativeBlueprintRepository) {
      throw UnsupportedError('宿主未提供角色展示投影端口');
    }
    final session = model.currentSession!;
    final character = session.character;
    final settings = model.captureSettings()!;
    final revision = session.revision;
    final blueprint = character.format == CharacterCardFormat.nyxCard
        ? await (repository as CharacterNativeBlueprintRepository)
              .loadNativeBlueprint(character.id)
        : null;
    _conversationRequire(access, 'variables.read');
    if (!identical(model.currentSession, session) ||
        !identical(session.character, character) ||
        session.revision != revision ||
        !model.isSettingsCurrent(settings)) {
      throw const NyxPluginRpcException('stale_context');
    }
    return {
      'characterId': character.id,
      'revision': revision,
      'statusHud':
          blueprint
              ?.presentationFrom(ChatRuleEvaluation.projectedVariables(session))
              .values
              .toList(growable: false) ??
          const [],
    };
  }

  @override
  Future<Map<String, Object?>> replaceCharacterDocument(
    NyxPluginAccess access,
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
    Uint8List? portrait,
  }) async {
    _check(access);
    final repository = characters;
    if (repository is! CharacterDocumentRepository) {
      throw UnsupportedError('宿主未提供公开角色文档端口');
    }
    final id = await _characterDocumentId(access, characterId);
    _check(access);
    final normalizedPortrait = portrait == null
        ? null
        : await BoundedRasterImage.normalize(portrait);
    _check(access);
    final encoded = await _encodeCharacterReplacePairAsync(content, expected);
    _check(access);
    final saved = await (repository as CharacterDocumentRepository)
        .replaceCardDocument(
          id,
          encoded.$1,
          expected: encoded.$2,
          portrait: normalizedPortrait,
          isCurrent: () {
            _check(access);
            return isCurrent;
          },
        );
    _check(access);
    _publishResourceChange();
    return {'id': saved.card.id, 'name': saved.card.name};
  }

  Future<String> _characterDocumentId(
    NyxPluginAccess access,
    String idOrName,
  ) async {
    if (idOrName == 'current') return model.currentSession!.character.id;
    if (idOrName.isEmpty) throw ArgumentError('角色标识不能为空');
    final repository = characters;
    if (repository == null) throw UnsupportedError('宿主未提供角色仓储');
    final items = await repository.loadImported();
    _check(access);
    final ids = items.where((item) => item.id == idOrName).toList();
    if (ids.length == 1) return ids.single.id;
    final names = items.where((item) => item.name == idOrName).toList();
    if (names.length != 1) throw StateError('角色不存在或名称冲突');
    return names.single.id;
  }

  @override
  Future<List<String>> listModels(
    NyxPluginAccess access, {
    required String baseUrl,
    required String apiKey,
  }) async {
    _check(access);
    final models = await connections.fetchModels(
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
    _check(access);
    return List.unmodifiable(models);
  }

  @override
  Future<Map<String, Object?>> readDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) async {
    _check(access);
    final session = model.currentSession!;
    final record = session.messageStream.messages[messageIndex];
    final entry = session.messageStream
        .projectEntries()
        .where((item) => item.record.id == record.id)
        .firstOrNull;
    final key = record.isOpening
        ? ChatDisplayText.openingKey(session.id)
        : entry == null || entry.turn == null
        ? ChatDisplayText.rowKey(session.id, record.id)
        : entry.isUserSide
        ? ChatDisplayText.userKey(session.id, entry.turn!.state.id)
        : ChatDisplayText.replyKey(session.id, entry.turn!.state.id);
    final displayed =
        display?.of(key, record.mes, sessionId: session.id) ?? record.mes;
    return {
      'message_id': messageIndex,
      'key': key,
      'text': record.mes,
      'displayed': displayed,
      'role': record.role.value,
      'hidden': record.hidden,
    };
  }

  @override
  Future<Map<String, Object?>> readScript(
    NyxPluginAccess access,
    String scriptId,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner == null) throw UnsupportedError('宿主未提供脚本端口');
    final result = await owner.readScript(access, scriptId);
    _check(access);
    return result;
  }

  @override
  Future<Map<String, Object?>> replaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner == null) throw UnsupportedError('宿主未提供脚本端口');
    final result = await owner.replaceScriptTrees(access, scriptId, trees);
    _check(access);
    return result;
  }

  @override
  Future<Map<String, Object?>> replaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner is! NyxPluginScriptMetadataPorts) {
      throw UnsupportedError('宿主未提供脚本元数据写入');
    }
    final result = await (owner as NyxPluginScriptMetadataPorts)
        .replaceScriptInfo(access, scriptId, info);
    _check(access);
    return result;
  }

  @override
  Future<List<Map<String, Object?>>> listModelProviders(
    NyxPluginAccess access,
  ) async {
    _check(access);
    final catalog = await connections.loadConfiguration();
    _check(access);
    return [
      for (final provider in catalog.providers)
        {'id': provider.id, 'name': provider.name},
    ];
  }

  @override
  int readConversationRevision(NyxPluginAccess access) {
    _check(access);
    return model.currentSession!.revision;
  }

  @override
  Future<Map<String, Object?>> readConversation(NyxPluginAccess access) {
    _require(access, 'chat.read');
    return readPluginConversation(access);
  }

  @override
  Future<Map<String, Object?>> commitConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) {
    _require(access, 'chat.write');
    return commitPluginConversation(
      access,
      expectedRevision: expectedRevision,
      operationId: operationId,
      change: change,
    );
  }

  @override
  Future<Map<String, Object?>> readConversationHistory(
    NyxPluginAccess access,
    String id,
  ) {
    _require(access, 'chat.read');
    return readPluginConversationHistory(access, id);
  }

  @override
  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
    int offset = 0,
  }) async {
    _check(access);
    return _readMessagePage(limit: limit, offset: offset);
  }

  @override
  Future<List<NyxPluginMessage>> readMessagePage(
    NyxPluginHostContext plugin, {
    required int limit,
    int offset = 0,
  }) async {
    _checkPluginContext(plugin);
    return _readMessagePage(limit: limit, offset: offset);
  }

  List<NyxPluginMessage> _readMessagePage({
    required int limit,
    required int offset,
  }) {
    RangeError.checkValueInInterval(limit, 1, 4096, 'limit');
    RangeError.checkNotNegative(offset, 'offset');
    final messages = model.currentSession!.messageStream.messages;
    final end = (messages.length - offset).clamp(0, messages.length);
    final start = (end - limit).clamp(0, end);
    return List.unmodifiable([
      for (final message in messages.getRange(start, end))
        NyxPluginMessage(
          id: message.id,
          role: message.role.value,
          text: message.mes,
          swipeIndex: message.swipeId,
          hidden: message.hidden,
          swipes: message.swipes,
        ),
    ]);
  }

  @override
  Future<void> setDraft(NyxPluginAccess access, String text) async {
    _check(access);
    if (text.length > maxDraftLength) throw const FormatException('草稿过长');
    model.setDraft(text);
  }

  @override
  Future<bool> sendMessage(NyxPluginAccess access, String text) async {
    _check(access);
    final trimmed = text.trim();
    if (trimmed.isEmpty || text.length > maxDraftLength) {
      throw const FormatException('消息内容无效或过长');
    }
    if (!model.canSend) {
      throw const NyxPluginRpcException('busy');
    }
    final sent = model.send(trimmed);
    if (!sent) {
      throw const NyxPluginRpcException('busy');
    }
    return true;
  }

  @override
  Future<PluginPopupResult> showPluginPopup(
    NyxPluginAccess access,
    PluginPopupRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    bool current() {
      _check(access);
      return requestCurrent();
    }

    final result = await service.popup(
      request,
      owner: access,
      isCurrent: current,
      cancelled: Future.any<void>([access.revoked, cancelled]),
    );
    _check(access);
    if (!requestCurrent()) throw const PluginInteractionCancelled();
    return result;
  }

  @override
  Future<String> showPluginNotice(
    NyxPluginAccess access,
    PluginNoticeRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    final id = await service.notify(
      request,
      owner: access,
      isCurrent: () {
        _check(access);
        return requestCurrent();
      },
      cancelled: Future.any<void>([access.revoked, cancelled]),
    );
    _check(access);
    if (!requestCurrent()) throw const PluginInteractionCancelled();
    return id;
  }

  @override
  Future<void> clearPluginNotices(NyxPluginAccess access, {String? id}) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    await service.clearNotices(owner: access, id: id);
    _check(access);
  }

  @override
  Future<TableDocument?> tableSnapshot(NyxPluginAccess access, String table) {
    _require(access, 'tables.read');
    return _tableService.snapshot(_tableContext(access), table);
  }

  @override
  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  ) {
    _require(access, 'tables.read');
    return _tableService.read(_tableContext(access), table);
  }

  @override
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) {
    _require(access, 'tables.write');
    return _tableService.replace(_tableContext(access), table, rows);
  }

  @override
  Future<void> openTables(NyxPluginAccess access) {
    _require(access, 'tables.read');
    return _tableService.open(_tableContext(access));
  }

  @override
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) => _tableService.review(_tableContext(access), draft);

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
  Future<String?> generate(NyxPluginAccess access, String prompt) =>
      requestSession(access, prompt);

  @override
  Future<String?> requestSession(
    NyxPluginAccess access,
    String prompt, {
    int? maxChatHistory,
  }) async {
    _require(access, 'chat.generate');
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
      final release = _registrations[access.pluginId]?.release;
      final grant = model.currentSession!.pluginGrants
          .where(
            (grant) =>
                grant.id == access.pluginId && grant.digest == access.digest,
          )
          .firstOrNull;
      lease.started = true;
      final operation = release != null
          ? model.startNativePluginGeneration(
              release: release,
              authorization: authorization,
              token: lease.token,
              expectedRevision: lease.revision,
              input: prompt,
              maxChatHistory: maxChatHistory,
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
              maxChatHistory: maxChatHistory,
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
    final scriptAsset = _scriptBindings[access.pluginId]?.readAsset;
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
