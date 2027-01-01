// 协调会话、替代回复与可取消生成，支持备份冻结排空和恢复后旧实例退役。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:crypto/crypto.dart';
import 'package:nyx/features/rules/data/mappers/rule_pack_codec.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/core/platform/takeover_debug.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/stories/domain/services/chat_token_counter.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';
import 'package:nyx/features/plugins/public/nyx_plugin_public.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';

import '../../domain/services/chat_plugin_authorization.dart';

import '../../domain/repositories/plugin_model_generation_repository.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_tokenizer.dart';
import 'package:nyx/features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/services/table_prompt_formatter.dart';
import 'package:nyx/features/library/data/services/native_character_resources.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';

import '../../data/services/nyx_card_state_transfer.dart';
import '../../domain/services/chat_resource_compiler.dart';
import '../../domain/services/chat_rule_evaluation.dart';
import '../../domain/services/chat_turn_planner.dart';

import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_launch_request.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/domain/services/chat_memory_note.dart';
import '../../domain/services/chat_memory_recall.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

import '../../domain/use_cases/chat_auxiliary_generation.dart';
import '../../domain/use_cases/chat_plugin_generation_operation.dart';
import '../../domain/models/chat_appearance_overrides.dart';
import '../../domain/models/chat_auxiliary_generation_input.dart';
import '../../domain/models/chat_character_overrides.dart';
import '../../domain/models/chat_candidate_identity.dart';

import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_stream_writes.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_sampling_overrides.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_note.dart';
import '../../domain/models/chat_story_script.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/chat_world_map.dart';
import '../../domain/models/chat_prompt_preview.dart';
import '../../domain/models/chat_request_budget.dart';
import '../../domain/services/chat_memory_summary.dart';
import '../../domain/services/chat_message_translation.dart';

import 'package:nyx/features/translate/domain/models/translation_language.dart';

import '../../domain/services/chat_generation_prompt_planner.dart';
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_prompt_parts.dart';
import '../../domain/models/chat_prompt_variables.dart';
import '../../domain/repositories/global_variable_repository.dart';
import '../../domain/models/variable_address.dart';
import '../../domain/services/variable_document_owner.dart';
import '../../domain/models/variable_snapshot.dart';
import '../../domain/models/variable_values.dart';
import '../../domain/services/variable_write_port.dart';
import '../../data/services/variable_write_adapter.dart';
import 'chat_attachment_draft.dart';
import 'chat_prompt_preview_request.dart';
import 'chat_shared_variable_reader.dart';
import 'chat_variable_scope.dart';
import 'chat_variable_view.dart';
import 'chat_request_assembly.dart';
import '../../domain/models/chat_worldbook_settings.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/repositories/session_operation_repository.dart';
import '../../domain/models/session_operation.dart';
import '../../domain/services/chat_card_structural_plan.dart';
import '../../domain/services/chat_message_editor.dart';
import '../../domain/services/chat_message_stream_record_replacement.dart';
import '../../domain/services/plugin_conversation_mutation.dart';
import '../../domain/services/reply_variable_projection.dart';
import 'chat_branch_controller.dart';
import 'chat_deferred_presentation_store.dart';
import 'chat_session_event_ledger.dart';
import '../../domain/services/chat_request_byte_estimator.dart';
import '../../domain/services/chat_session_read_source.dart';
import '../../domain/services/chat_batch_visibility.dart';
import '../../domain/services/chat_usage_purpose.dart';
import 'chat_generation_attempt.dart';
import 'chat_group_speaker_controller.dart';
import 'chat_generation_runner.dart';
import 'chat_message_edit.dart';
import 'chat_model_selection_view_model.dart';
import 'chat_message_target.dart';
import 'chat_persona_binding.dart';
import 'chat_session_catalog.dart';
import 'chat_session_persistence.dart';
import 'chat_session_settings_token.dart';
import '../../data/services/chat_opening_preparation.dart';
import '../../data/services/chat_table_extraction_source.dart';
import '../services/chat_auto_summary_scheduler.dart';
import '../services/chat_compaction_scheduler.dart';
import '../services/chat_world_map_scheduler.dart';
import '../services/session_operation_coordinator.dart';

part 'chat_card_generation_authorization.dart';
part 'chat_prompt_input_loader.dart';
part 'chat_message_editor.dart';
part 'chat_session_settings_controller.dart';
part 'chat_generation_flow.dart';
part 'chat_plugin_generation_policy.dart';
part 'chat_plugin_grants.dart';
part 'chat_plugin_conversation_writes.dart';
part 'chat_card_script_commits.dart';
part 'chat_native_message_writes.dart';
part 'chat_native_rule_engine.dart';
part 'chat_session_lifecycle.dart';
part 'chat_view_model_actions.dart';
part 'chat_view_model_plugin_ops.dart';

/// 输入控制器只订阅草稿值；不暴露可写通知器，也不转发其他会话通知。
abstract class _ChatViewModelBase extends ChangeNotifier {
  _ChatSessionSettingsController get _settings;
  _ChatMessageEditor get _messageEditor;
}

final class ChatViewModel extends _ChatViewModelBase
    with _ChatSessionSettingsFacadeMixin, _ChatMessageEditorFacadeMixin
    implements BackupWriterLifecycleOwner, ChatSessionReadSource {
  ChatViewModel({
    required this._connections,
    required ChatGenerationRepository generation,
    required ChatSessionRepository sessions,
    PluginPackageRepository? pluginPackages,
    this._selectDefaultPlugins,
    CharacterCard? initialCharacter,
    this._characters,
    this.resources,
    RegexMatcher? regexMatcher,
    PersonaRepository? personas,
    this._memory,
    this._memoryVectors,
    this._tables,
    this._rules,
    this._sessionOperations,
    this._onSessionDeleted,
    this._nativeCardRules,
    this._nativeCardPreferences,
    this._authorizeNativeCardRules,
    GlobalVariableRepository? globalVariables,
    this._nativePluginPrompts,
    this._beginNativePluginTurn,
    this._nativePluginInjections,
    this._consumeNativePluginEphemeral,
    this._nativePluginVariables,
    this._cardRuntimeHandlesWorldbooks,
    this._cardRuntimeHandlesRegex,
    this._cardRuntimeTextRewriter,
    this._debugActivePlugins,
    this._tokenizerProvider = const UnsupportedChatWorldbookTokenizerProvider(),
    Duration checkpointInterval = const Duration(milliseconds: 500),
  }) : _defaultMaxTokens = generation is ChatGenerationDefaults
           ? (generation as ChatGenerationDefaults).maxTokens
           : 1024,
       _maxRequestBytes = generation is ChatGenerationByteLimit
           ? (generation as ChatGenerationByteLimit).maxRequestBytes
           : null,
       _runner = ChatGenerationRunner(generation),
       _regexMatcher = regexMatcher,
       _planner = ChatTurnPlanner(regexMatcher),
       _personas = ChatPersonaBinding(personas) {
    final Object? characters = _characters;
    _variables = ChatVariableScope(
      ChatSharedVariableReader(
        global: globalVariables,
        characters: characters is CharacterVariableRepository
            ? characters
            : null,
      ),
    );
    _catalog = ChatSessionCatalog(repository: sessions, onChanged: _notify);
    _persistence = ChatSessionPersistence(
      repository: sessions,
      onChanged: _notify,
      checkpointInterval: checkpointInterval,
    );
    _resourcePreviewChanges = resources?.changes.listen((_) {
      _previewEpoch++;
      _notify();
    });
    _pendingInitialCharacter = initialCharacter;
    _pluginGrants.attach(pluginPackages);
    ready = loadSessions();
  }

  final ModelConnectionRepository _connections;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final CharacterRepository? _characters;
  final Future<List<ChatPluginGrant>?> Function(List<PluginInstallation>)?
  _selectDefaultPlugins;
  late final _pluginGrants = _ChatPluginGrantsOwner(this);

  void updatePluginPackages(PluginPackageRepository? packages) {
    _pluginGrants.attach(packages);
    _notify();
  }

  final ResourceCatalogRepository? resources;
  final ChatGenerationRunner _runner;
  final int _defaultMaxTokens;
  final int? _maxRequestBytes;
  final ChatTurnPlanner _planner;
  final RegexMatcher? _regexMatcher;
  final ChatPersonaBinding _personas;
  final MemoryRepository? _memory;
  final _attachmentDraft = ChatAttachmentDraft();
  late final _modelSelection = ChatModelSelectionViewModel(
    _connections,
    tokenizerProvider: _tokenizerProvider,
    defaultMaxTokens: _defaultMaxTokens,
  );

  List<ChatImageAttachment> get draftImages =>
      _attachmentDraft.imagesOf(sessionId);

  bool addDraftImage(
    ChatImageAttachment image, {
    required String expectedSessionId,
  }) {
    if (!_attachmentDraft.add(
      image: image,
      sessionId: sessionId,
      expectedSessionId: expectedSessionId,
      enabled: canSend,
    )) {
      return false;
    }
    _previewEpoch++;
    _notify();
    return true;
  }

  void removeDraftImage(int index) {
    if (!_attachmentDraft.remove(
      sessionId: sessionId,
      enabled: canSend,
      index: index,
    )) {
      return;
    }
    _previewEpoch++;
    _notify();
  }

  final MemoryVectorIndexer? _memoryVectors;
  final Future<void> Function(String sessionId)? _onSessionDeleted;
  final FutureOr<List<String>> Function()? _nativePluginPrompts;
  final void Function() Function(
    NyxPluginTurnContext context,
    bool Function() isCurrent,
  )?
  _beginNativePluginTurn;
  final List<NyxPromptInjection> Function()? _nativePluginInjections;
  final void Function(List<NyxPromptInjection> used)?
  _consumeNativePluginEphemeral;
  final _nativePromptSnapshots = Expando<List<NyxPromptInjection>>();
  final _nativeRawOperations = <void Function()>{};
  final _nativeRawConversations =
      Expando<
        ({
          String sessionId,
          int revision,
          ModelTarget? target,
          ModelConnection connection,
        })
      >();
  final Map<String, Object?> Function()? _nativePluginVariables;
  final bool Function()? _cardRuntimeHandlesWorldbooks;
  final bool Function()? _cardRuntimeHandlesRegex;
  final NyxCardTextRewriter? Function()? _cardRuntimeTextRewriter;
  final List<String> Function()? _debugActivePlugins;

  bool get cardRuntimeHandlesRegex => _cardRuntimeHandlesRegex?.call() ?? false;

  Future<List<String>> Function(
    List<({String text, String placement, int? depth})> texts,
    String stage,
  )?
  get cardRuntimeRegexRewrite {
    final rewriter = _cardRuntimeTextRewriter?.call();
    if (rewriter == null || !cardRuntimeHandlesRegex) return null;
    return (texts, stage) => rewriter.rewriteTexts(texts, stage: stage);
  }
  final TableRepository? _tables;
  final RuleRepository? _rules;
  final SessionOperationRepository? _sessionOperations;
  late final SessionOperationCoordinator _postReplyOps =
      SessionOperationCoordinator(
        repository: _sessionOperations,
        currentSession: () => currentSession,
        findSession: _operationSession,
      );
  ChatSession? _recoveredOpsSession;
  Object? _operationRecovery;
  bool _operationRecoveryRequested = false;
  bool _waitingForReplyProjection = false;
  final Future<RulePack?> Function(ChatSession)? _nativeCardRules;
  final Future<NyxCardPreferences?> Function(ChatSession)?
      _nativeCardPreferences;
  final Future<bool> Function(ChatSession, RulePack)? _authorizeNativeCardRules;
  final Set<ChatTableExtractionSource> _tableExtractionSources = {};
  StreamSubscription<TableChangeEvent>? _tableChanges;
  String? _tableSessionId;
  late final ChatVariableScope _variables;
  late final _promptInputs = _ChatPromptInputLoader(this);
  late final ChatSessionCatalog _catalog;
  late final ChatSessionPersistence _persistence;
  late final Future<void> ready;
  final Map<String, ChatGenerationAttempt> _attempts =
      <String, ChatGenerationAttempt>{};
  ChatGenerationAttempt? get _attempt {
    final id = currentSession?.id;
    return id == null ? null : _attempts[id];
  }

  void _setAttempt(ChatGenerationAttempt attempt) {
    _attempts[attempt.session.id] = attempt;
  }

  void _clearAttempt(ChatGenerationAttempt attempt) {
    if (identical(_attempts[attempt.session.id], attempt)) {
      _attempts.remove(attempt.session.id);
    }
  }
  static const _impersonationPreviewInterval = Duration(milliseconds: 33);
  Timer? _impersonationPreviewTimer;
  late final _generation = _ChatGenerationFlow(this);
  @override
  late final _messageEditor = _ChatMessageEditor(this);
  @override
  late final _settings = _ChatSessionSettingsController(this);

  void stop() => _generation.stop();
  ChatAuxiliaryGeneration? _pluginGeneration;
  late final _pluginGenerationPolicy = _ChatPluginGenerationPolicyOwner(this);
  Future<String>? _pluginGenerationWork;
  ChatAuxiliaryGeneration? _cardGeneration;
  Future<String>? _cardGenerationWork;
  ChatAuxiliaryGeneration? _ruleGeneration;
  ({ChatMemorySummary attempt, bool Function() isCurrent})? _memorySummary;
  late final autoSummary = ChatAutoSummaryScheduler(
    memory: _memory,
    session: () => currentSession,
    captureSettings: captureSettings,
    isSettingsCurrent: isSettingsCurrent,
    isIdle: () => _memorySummary == null && canChangeModel,
    canEditSettings: () => canChangeModel,
    start: (token) => startMemorySummary(token, background: true),
    runOperation: ({
      required session,
      required turn,
      required scopeSuffix,
      required payload,
      required reconcileOnly,
      required action,
      required reconcile,
    }) async {
      final outcome = await _postReplyOps.runChecked(
        session: session,
        turn: turn,
        kind: SessionOperationKind.memorySummary,
        scopeSuffix: scopeSuffix,
        payload: payload,
        action: reconcileOnly ? reconcile : action,
        reconcile: reconcile,
      );
      return outcome.succeeded;
    },
    persist: (session) {
      _changed(session);
      return _trackWrite(_persistence.save(session));
    },
  );
  late final compaction = ChatCompactionScheduler(
    connections: _connections,
    generation: _runner.repository,
    resources: resources,
    runOperation: ({
      required session,
      required turnIds,
      required reconcileOnly,
      required action,
    }) => _runBoundOperation(
          session,
          SessionOperationKind.volumeCompaction,
          action,
          scopeSuffix: sha256.convert(utf8.encode(jsonEncode(turnIds))).toString(),
          payload: {'turnIds': turnIds},
          allowRunningRecovery: reconcileOnly,
        ),
    tokenizerProvider: _tokenizerProvider,
    defaultReplyTokens: _defaultMaxTokens,
    session: () => currentSession,
    captureSettings: captureSettings,
    isSettingsCurrent: isSettingsCurrent,
    isIdle: () =>
        _memorySummary == null && !autoSummary.running && canChangeModel,
    persist: (session) {
      _changed(session);
      return _trackWrite(_persistence.save(session));
    },
  );
  late final worldMap = ChatWorldMapScheduler(
    connections: _connections,
    generation: _runner.repository,
    tokenizerProvider: _tokenizerProvider,
    session: () => currentSession,
    captureSettings: captureSettings,
    isSettingsCurrent: isSettingsCurrent,
    isIdle: () =>
        _operationRecovery == null &&
        _memorySummary == null &&
        !autoSummary.running &&
        !compaction.running &&
        canChangeModel,
    runOperation: (session, turn, scopeSuffix, execute, {
      required bool allowRunningRecovery,
    }) => _postReplyOps.runChecked(
      session: session,
      turn: turn,
      kind: SessionOperationKind.worldMapSync,
      scopeSuffix: scopeSuffix,
      payload: {'scope': scopeSuffix},
      action: execute,
      allowRunningRecovery: allowRunningRecovery,
    ),
    saveMap: _saveWorldMapCandidate,
    memory: _memory,
    tables: _tables,
  );
  final Map<String, Future<bool>> _acceptanceSaves = {};
  final Map<String, Future<bool>> _pluginGrantSaves = {};
  final Set<Future<void>> _inFlightWrites = {};
  final Set<Future<void>> _generationTasks = {};
  final Set<Future<void>> _catalogLoads = {};
  bool _disposed = false;
  bool _disposeStarted = false;
  bool _backupWritesFrozen = false;
  bool get _writesFrozen => _backupWritesFrozen;
  bool _loadNeedsApply = false;
  bool _drainWriteFailed = false;
  bool _retiredAfterRestore = false;
  String _unselectedDraft = '';
  int _previewEpoch = 0;
  StreamSubscription<void>? _resourcePreviewChanges;
  CharacterCard? _pendingInitialCharacter;
  int _settingsEpoch = 0;
  final _readActivations = Expando<({int epoch, Object identity})>();
  int _generationEpoch = 0;
  int _selectionEpoch = 0;
  String? characterSelectionError;
  bool _editingMessage = false;
  ChatSession? _nativeMessageWriteSession;
  String? _pendingNativeMessageDraft;
  bool _committingCardScript = false;
  bool _savingSessionSettings = false;
  final _eventLedger = ChatSessionEventLedger();

  /// 每次用户回合落盘成功后递增，供只读观察者区分“已保存”和“刚显示”。
  int get acceptedTurnSerial => _eventLedger.acceptedTurnSerial(sessionId);

  String? get acceptedTurnId => _eventLedger.acceptedTurnId(sessionId);

  /// 当前会话成功完成的回复序号；每个有效 complete attempt 恰好递增一次。
  int get completedReplySerial => _eventLedger.completedReplySerial(sessionId);

  /// 当前会话最近成功完成的回复所属 turn；尚无事件时为 null。
  String? get completedReplyTurnId =>
      _eventLedger.completedReplyTurnId(sessionId);

  bool get completedReplyWasRecovered =>
      _eventLedger.completedReplyWasRecovered(sessionId);

  /// 最近一次消息编辑事件；供会话宿主向插件发布 `chat.message.edited`。
  ChatEditedMessageEvent? get editedMessageEvent =>
      _eventLedger.editedMessageEvent(sessionId);

  /// 最近一次消息或候选删除事件；供会话宿主发布 `chat.message.deleted`。
  ChatDeletedMessageEvent? get deletedMessageEvent =>
      _eventLedger.deletedMessageEvent(sessionId);

  /// 最近一次取消生成事件；供会话宿主发布 `chat.generation.cancelled`。
  ChatCancelledGenerationEvent? get cancelledGenerationEvent =>
      _eventLedger.cancelledGenerationEvent(sessionId);

  /// 最近一次重生成完成事件；供会话宿主发布 `chat.reply.regenerated`。
  ChatRegeneratedReplyEvent? get regeneratedReplyEvent =>
      _eventLedger.regeneratedReplyEvent(sessionId);

  void _recordMessageEdited(
    String id, {
    String? messageId,
    String? turnId,
    required String part,
  }) => _eventLedger.recordMessageEdited(
    id,
    messageId: messageId,
    turnId: turnId,
    part: part,
  );

  void _recordMessageDeleted(
    String id, {
    String? messageId,
    String? turnId,
    required String part,
    int count = 1,
  }) => _eventLedger.recordMessageDeleted(
    id,
    messageId: messageId,
    turnId: turnId,
    part: part,
    count: count,
  );

  void _recordGenerationCancelled(String id, {String? turnId}) =>
      _eventLedger.recordGenerationCancelled(id, turnId: turnId);

  void _recordReplyRegenerated(
    String id, {
    String? turnId,
    required int swipeIndex,
  }) => _eventLedger.recordReplyRegenerated(
    id,
    turnId: turnId,
    swipeIndex: swipeIndex,
  );

  PluginSessionPolicy? get pluginGenerationPolicy =>
      _pluginGenerationPolicy.policy;

  /// 插件运行中仍可撤销生成权限；不受一般资源编辑的 busy 门限制。
  bool get canChangePluginGenerationMode =>
      !_disposeStarted &&
      captureSettings() != null &&
      !_savingSessionSettings &&
      !_editingMessage &&
      _attempt == null &&
      _cardGeneration == null &&
      _ruleGeneration == null &&
      _memorySummary == null &&
      !_acceptanceSaves.containsKey(sessionId) &&
      !_pluginGrantSaves.containsKey(sessionId);

  Future<bool> setPluginGenerationMode(
    ChatSessionSettingsToken token,
    PluginGenerationMode mode, {
    required PluginGenerationMode expected,
  }) => _pluginGenerationPolicy.setMode(token, mode, expected: expected);

  ChatSessionSettingsToken? captureSettings() {
    final session = currentSession;
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        session == null ||
        _persistence.isDeleting(session.id)) {
      return null;
    }
    return ChatSessionSettingsToken(
      sessionId: session.id,
      epoch: _settingsEpoch,
    );
  }

  bool isSettingsCurrent(ChatSessionSettingsToken token) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      _catalog.ready &&
      token.epoch == _settingsEpoch &&
      token.sessionId == sessionId &&
      !_persistence.isDeleting(token.sessionId);

  /// 将普通记忆页的提取来源绑定到本次会话设置入口，不经过插件授权。
  ChatTableExtractionSource? captureTableExtractionSource(
    ChatSessionSettingsToken token,
  ) {
    final session = currentSession;
    if (session == null || !isSettingsCurrent(token)) return null;
    final source = ChatTableExtractionSource(
      session: session,
      isSessionCurrent: () =>
          identical(currentSession, session) && isSettingsCurrent(token),
      canCapture: () => canChangeModel,
    );
    _tableExtractionSources.add(source);
    return source;
  }

  void releaseTableExtractionSource(ChatTableExtractionSource source) {
    _tableExtractionSources.remove(source);
    source.dispose();
  }

  @override
  ChatSessionReadLease? captureReadSession() {
    final token = captureSettings();
    final session = currentSession;
    if (token == null || session == null) return null;
    var activation = _readActivations[session];
    if (activation == null || activation.epoch != token.epoch) {
      activation = (epoch: token.epoch, identity: Object());
      _readActivations[session] = activation;
    }
    return ChatSessionReadLease(
      sessionId: session.id,
      activation: activation.identity,
      isCurrent: () =>
          identical(currentSession, session) && isSettingsCurrent(token),
      readSession: session.snapshot,
      readVariables: () => _variables.view(session).snapshot(),
    );
  }

  bool get canChangeModel =>
      captureSettings() != null &&
      !busy &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_persistence.isDeleting(sessionId!) &&
      !_acceptanceSaves.containsKey(sessionId) &&
      !_pluginGrantSaves.containsKey(sessionId);

  late final _groupSpeakers = ChatGroupSpeakerController(
    repository: _runner.repository,
    tokenizerProvider: _tokenizerProvider,
    isCurrent: _current,
    saveSession: (session) => _trackWrite(_persistence.save(session)),
    notify: _notify,
    decisionTarget: _modelSelection.decisionTarget,
  );

  /// 无群聊时以当前会话角色为首位建立成员快照，不重建已有消息流。
  bool get canChangeResources => canChangeModel;

  /// 卡片/插件脚本写会话级资源（如世界书）仅替换 resources，经 saveGuarded 修订号 CAS 保护，
  /// 允许在主对话或辅助生成期间提交，避免生成阶段触发资源更新失败。
  bool get canCommitCardResources =>
      captureSettings() != null &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_persistence.isDeleting(sessionId!) &&
      !_acceptanceSaves.containsKey(sessionId) &&
      !_pluginGrantSaves.containsKey(sessionId);

  bool canManageSession(String id) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      _catalog.ready &&
      _catalog.find(id) != null &&
      !_persistence.isDeleting(id) &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_attempts.containsKey(id) &&
      !_acceptanceSaves.containsKey(id) &&
      !_pluginGrantSaves.containsKey(id);

  bool get catalogReady => _catalog.ready;

  bool get isCurrentSessionDeleting {
    final id = sessionId;
    return id != null && _persistence.isDeleting(id);
  }

  bool canDeleteSession(String id) =>
      canManageSession(id) && _persistence.supportsDeletion;

  Future<bool> renameSession(String id, String value) async {
    final title = value.trim();
    if (!canManageSession(id) || !ChatSession.isValidTitle(title)) return false;
    final session = _catalog.find(id)!;
    if (session.customTitle != title) {
      session.customTitle = title;
      session.changed(DateTime.now().toUtc());
      _notify();
    }
    return _trackWrite(_persistence.save(session));
  }

  Future<bool> deleteSession(String id) async {
    if (!canDeleteSession(id)) return false;
    _selectionEpoch++;
    final session = _catalog.find(id)!;
    if (identical(currentSession, session)) _settingsEpoch++;
    await autoSummary.cancelAndWait();
    await compaction.cancelAndWait();
    await worldMap.cancelAndWait();
    final operation = _trackWrite(_persistence.delete(session));
    _notify();
    final deleted = await operation;
    if (!deleted) {
      _notify();
      return false;
    }
    try {
      await _deleteSessionMemory(id);
    } finally {
      if (identical(currentSession, session)) _settingsEpoch++;
      _clearDeferredPresentation(id);
      _eventLedger.removeSession(id);
      _catalog.remove(session);
      _persistence.finishDeletion(id);
      _notify();
    }
    return true;
  }

  Future<void> _deleteSessionMemory(String sessionId) async {
    final memory = _memory;
    final onSessionDeleted = _onSessionDeleted;
    await Future.wait<void>([
      if (memory is SessionMemoryDeletion)
        (memory as SessionMemoryDeletion).deleteSessionMemory(sessionId),
      if (_memoryVectors != null) _memoryVectors.deleteSession(sessionId),
      if (_sessionOperations != null) _sessionOperations.deleteSession(sessionId),
      if (onSessionDeleted != null) onSessionDeleted(sessionId),
    ]);
  }

  ChatSession? _operationSession(String id) =>
      _disposed || _writesFrozen || _retiredAfterRestore || _persistence.isDeleting(id)
          ? null
          : _catalog.find(id);

  Future<bool> _saveWorldMapCandidate(
    ChatSession session,
    ChatWorldMap candidate,
    int expectedRevision,
    bool Function() isCurrent,
  ) async {
    if (!canChangeModel ||
        !identical(currentSession, session) ||
        session.revision != expectedRevision ||
        !isCurrent()) {
      return false;
    }
    try {
      final pending = ChatSession.fromSnapshot(session.snapshot())
        ..worldMap = candidate
        ..changed(DateTime.now().toUtc());
      return await _publishSessionCandidate(
        session,
        pending.snapshot(),
        expectedRevision: expectedRevision,
        isCurrent: isCurrent,
        publishChanges: () => session.worldMap = candidate,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> _runBoundOperation(
    ChatSession session,
    SessionOperationKind kind,
    Future<bool> Function() action, {
    required String scopeSuffix,
    required Map<String, Object?> payload,
    bool allowRunningRecovery = false,
  }) async {
    final turn = session.turns.reversed
        .where((item) => item.status == ChatTurnStatus.complete)
        .firstOrNull;
    if (turn == null) return false;
    final outcome = await _postReplyOps.runChecked(
      session: session,
      turn: turn,
      kind: kind,
      scopeSuffix: scopeSuffix,
      payload: payload,
      action: action,
      allowRunningRecovery: allowRunningRecovery,
    );
    return outcome.succeeded;
  }

  Future<bool> runReplyImageOperation({
    required ChatSession session,
    required ChatTurn turn,
    required Future<bool> Function(bool Function() isCurrent) action,
    String scope = 'auto',
  }) async {
    final token = captureSettings();
    if (token == null || !identical(currentSession, session)) return false;
    final branch = computeSessionBranchKey(session);
    final candidateId = turn.assistantCandidateIdAt(turn.selectedReply);
    bool current() {
      if (candidateId == null ||
          !identical(currentSession, session) ||
          !identical(_operationSession(session.id), session) ||
          !isSettingsCurrent(token) ||
          computeSessionBranchKey(session) != branch) {
        return false;
      }
      final liveTurn = session.turns.lastOrNull;
      return liveTurn != null &&
          liveTurn.id == turn.id &&
          liveTurn.status == ChatTurnStatus.complete &&
          liveTurn.selectedReply == turn.selectedReply &&
          liveTurn.assistantCandidateIdAt(liveTurn.selectedReply) == candidateId;
    }

    if (!current()) return false;
    final outcome = await _postReplyOps.runChecked(
      session: session,
      turn: turn,
      kind: SessionOperationKind.imageGeneration,
      scopeSuffix: scope,
      payload: {'scope': scope},
      action: () async => current() && await action(current) && current(),
    );
    return outcome.succeeded && current();
  }

  Future<void> _indexReply(ChatSession session, ChatTurn turn) async {
    final branch = computeSessionBranchKey(session);
    await _postReplyOps.run(
      session: session,
      turn: turn,
      kind: SessionOperationKind.memoryIndex,
      action: () => scheduleChatMemoryIndex(
        repository: _memory,
        indexer: _memoryVectors,
        session: session,
        isCurrent: () => identical(_operationSession(session.id), session) &&
            computeSessionBranchKey(session) == branch,
      ),
    );
  }

  void retryReplyVariableRecovery() {
    final session = _recoveredOpsSession;
    if (!_waitingForReplyProjection ||
        _operationRecovery != null ||
        session == null ||
        !identical(currentSession, session) ||
        !identical(_operationSession(session.id), session) ||
        !ReplyVariableProjection.isInstalledFor(session.id)) {
      return;
    }
    _startOperationRecovery(session, variablesOnly: true);
  }

  void _startOperationRecovery(
    ChatSession session, {
    bool variablesOnly = false,
  }) {
    if (_operationRecovery != null) {
      if (identical(_recoveredOpsSession, session)) {
        _operationRecoveryRequested = true;
      }
      return;
    }
    final recovery = Object();
    _operationRecovery = recovery;
    _operationRecoveryRequested = false;
    _waitingForReplyProjection = false;
    unawaited(
      _recoverSessionOperations(session, recovery, variablesOnly: variablesOnly)
          .catchError((Object error) {
            debugPrint('Session operation recovery: ${error.runtimeType}');
          })
          .whenComplete(() {
            if (!identical(_operationRecovery, recovery)) return;
            _operationRecovery = null;
            final rerun = _operationRecoveryRequested;
            _operationRecoveryRequested = false;
            if (rerun &&
                identical(currentSession, session) &&
                identical(_operationSession(session.id), session)) {
              _startOperationRecovery(session);
              return;
            }
            retryReplyVariableRecovery();
            _scheduleSessionBackgroundWork();
          }),
    );
  }

  Future<void> _recoverSessionOperations(
    ChatSession session,
    Object recovery, {
    required bool variablesOnly,
  }) async {
    bool current() => identical(_operationRecovery, recovery) &&
        identical(currentSession, session) &&
        identical(_operationSession(session.id), session);

    final pending = await _postReplyOps.recoverPending(session);
    for (final op in pending) {
      if (variablesOnly && op.kind != SessionOperationKind.mvuSettlement) {
        continue;
      }
      if (!current()) return;
      final running = op.status == SessionOperationStatus.running;
      final targetTurn = session.turns
          .where(
            (item) =>
                item.id == op.turnId &&
                item.status == ChatTurnStatus.complete,
          )
          .firstOrNull;
      if (targetTurn == null) continue;
      switch (op.kind) {
        case SessionOperationKind.mvuSettlement:
          final requiresProjection = op.payload['requiresReplyProjection'];
          final prefix = op.payload['continuationPrefix'] ?? '';
          final settledBranch = op.payload['settledBranchKey'];
          final regeneration = op.payload['regeneration'];
          final rawRulePack = op.payload['rulePack'];
          final rawRuleState = op.payload['ruleState'];
          final ruleAuthorized = op.payload['ruleAuthorized'];
          final ruleRequiresAuthorization =
              op.payload['ruleRequiresAuthorization'];
          RulePack? rulePack;
          Map<String, Object?>? ruleState;
          try {
            if (requiresProjection is! bool ||
                prefix is! String ||
                (settledBranch != null && settledBranch is! String) ||
                regeneration is! bool ||
                ruleAuthorized is! bool ||
                ruleRequiresAuthorization is! bool ||
                (rawRulePack == null &&
                    (rawRuleState != null ||
                        ruleAuthorized ||
                        ruleRequiresAuthorization)) ||
                (rawRulePack != null && rawRuleState is! Map)) {
                throw const FormatException('MVU recovery payload is invalid');
              }
            if (rawRulePack != null) {
              rulePack = RulePackCodec.fromJson(
                Map<String, Object?>.from(rawRulePack as Map),
              );
              ruleState = Map<String, Object?>.from(rawRuleState as Map);
            }
          } catch (_) {
            await _postReplyOps.failInterrupted(op);
            continue;
          }
          if (!targetTurn.assistantText.startsWith(prefix)) {
            await _postReplyOps.failInterrupted(op);
            continue;
          }

          bool isRuleAuthorized() {
            if (ruleAuthorized != true) return false;
            if (ruleRequiresAuthorization != true) return true;
            final token = captureSettings();
            if (token == null ||
                token.sessionId != session.id ||
                !isSettingsCurrent(token)) {
              return false;
            }
            final digest = sha256
                .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(rulePack!))))
                .toString();
            return isPluginGrantActive(
              token,
              ChatPluginGrant(
                id: 'nyx-card-rules',
                digest: digest,
                capabilities: const {'card.rules'},
              ),
            );
          }

          bool readyToRun() {
            if (!current()) return false;
            final last = session.turns.lastOrNull;
            final branch = computeSessionBranchKey(session);
            final matchesBranch = branch == op.branchKey ||
                (settledBranch is String && branch == settledBranch);
            if (last == null ||
                last.status != ChatTurnStatus.complete ||
                !matchesBranch ||
                !op.matchesBinding(
                  liveBranchKey: op.branchKey,
                  liveSessionRevision: session.revision,
                  liveTurnId: last.id,
                  liveSwipeIndex: last.selectedReply,
                )) {
              return false;
            }
            if (requiresProjection != true ||
                ReplyVariableProjection.isInstalledFor(session.id)) {
              return true;
            }
            _waitingForReplyProjection = true;
            return false;
          }

          if (!readyToRun()) continue;
          final outcome = await _postReplyOps.runChecked(
            session: session,
            turn: targetTurn,
            kind: op.kind,
            idempotencyKeyOverride: op.idempotencyKey,
            payload: op.payload,
            allowRunningRecovery: true,
            settledBranchKey: () => computeSessionBranchKey(session),
            action: () async {
              if (!readyToRun()) throw const SessionOperationDeferred();
              final originalStream = session.messageStream;
              final originalDraft = session.draft;
              final originalDraftRevision = session.draftRevision;
              final originalRestoredTurnId = session.restoredTurnId;
              final originalPendingSpeaker = session.pendingGroupSpeaker;
              if (requiresProjection != false) {
                session.releaseReplyVariables(session.turns.last, prefix: prefix);
              }
              if (rulePack != null) {
                ChatRuleEvaluation.completePrepared(
                  session,
                  session.turns.last,
                  pack: rulePack,
                  state: ruleState!,
                  isAuthorized: isRuleAuthorized,
                );
              }
              if (regeneration && session.restoredTurnId == op.turnId) {
                session.draft = '';
                session.draftRevision++;
                session.restoredTurnId = null;
              }
              session.pendingGroupSpeaker = null;
              final settledStream = session.messageStream;
              final settledDraftRevision = session.draftRevision;
              final settledBranchKey = computeSessionBranchKey(session);
              try {
                await _postReplyOps.recordSettledBranch(
                  session,
                  targetTurn,
                  op.branchKey,
                  settledBranchKey,
                  idempotencyKeyOverride: op.idempotencyKey,
                );
              } catch (_) {
                if (identical(session.messageStream, settledStream)) {
                  session.replaceMessageStream(originalStream);
                }
                if (session.draftRevision == settledDraftRevision) {
                  session.draft = originalDraft;
                  session.draftRevision = originalDraftRevision;
                  session.restoredTurnId = originalRestoredTurnId;
                }
                session.pendingGroupSpeaker ??= originalPendingSpeaker;
                throw const SessionOperationDeferred();
              }
              final changed = !identical(originalStream, session.messageStream);
              final draftChanged = originalDraft != session.draft ||
                  originalDraftRevision != session.draftRevision ||
                  originalRestoredTurnId != session.restoredTurnId;
              if (changed || draftChanged) _changed(session);
              final saved = await _saveStable(session);
              if (!saved) {
                if (current()) {
                  if (identical(session.messageStream, settledStream)) {
                    session.replaceMessageStream(originalStream);
                  }
                  if (session.draftRevision == settledDraftRevision) {
                    session.draft = originalDraft;
                    session.draftRevision = originalDraftRevision;
                    session.restoredTurnId = originalRestoredTurnId;
                  }
                  session.pendingGroupSpeaker ??= originalPendingSpeaker;
                }
                return false;
              }
              if (changed && current()) _notifyOutsideBuild();
              return true;
            },
          );
          if (outcome == SessionOperationOutcome.executed && current()) {
            final recoveredTurn = session.turns.lastOrNull;
            if (recoveredTurn != null &&
                recoveredTurn.id == op.turnId &&
                recoveredTurn.selectedReply == op.swipeIndex) {
              _eventLedger.recordCompletedReply(
                session.id,
                recoveredTurn.id,
                recovered: true,
              );
              unawaited(_indexReply(session, recoveredTurn));
              _notifyOutsideBuild();
            }
          }
        case SessionOperationKind.memoryIndex:
          if (running) {
            await _postReplyOps.failInterrupted(op);
          } else {
            unawaited(_indexReply(session, targetTurn));
          }
        case SessionOperationKind.memorySummary:
          final count = op.payload['summaryCount'];
          final entryId = op.payload['entryId'];
          if (count is! int || entryId is! String ||
              !await autoSummary.resumeOperation(
                sessionId: session.id,
                turnId: op.turnId,
                summaryCount: count,
                entryId: entryId,
                reconcileOnly: running,
              )) {
            if (current()) await _postReplyOps.failInterrupted(op);
          }
        case SessionOperationKind.worldMapSync:
          final scope = op.payload['scope'];
          if (scope is! String) {
            if (current()) await _postReplyOps.failInterrupted(op);
            continue;
          }
          final outcome = await worldMap.resumePendingSync(
            session,
            scope,
            reconcileOnly: running,
          );
          if (outcome == SessionOperationOutcome.failed && current()) {
            await _postReplyOps.failInterrupted(op);
          }
        case SessionOperationKind.volumeCompaction:
          final ids = op.payload['turnIds'];
          if (ids is! List || ids.isEmpty || ids.any((id) => id is! String) ||
              !await compaction.resumeCompaction(
                sessionId: session.id,
                turnIds: ids.cast<String>(),
                reconcileOnly: running,
              )) {
            if (current()) await _postReplyOps.failInterrupted(op);
          }
        case SessionOperationKind.ruleEvaluation:
        case SessionOperationKind.imageGeneration:
          await _postReplyOps.failInterrupted(op);
      }
    }
  }

  bool get canEditMessages => canChangeModel;

  bool get canChangeOpening =>
      canChangeModel &&
      currentSession!.messageStream.turnLinks.isEmpty &&
      currentSession!.openingVisibility != ChatMessageVisibility.deleted &&
      currentSession!.openingChoices.length > 1;

  final _detachedSessionWrites = <String>{};

  bool isPluginGrantActive(
    ChatSessionSettingsToken token,
    ChatPluginGrant grant,
  ) =>
      isSettingsCurrent(token) &&
      _pluginGrants.isActive(currentSession!, grant);

  bool get canRegenerate {
    final current = currentSession;
    final stream = current?.messageStream;
    if (!canSend ||
        current == null ||
        stream == null ||
        stream.turnLinks.isEmpty) {
      return false;
    }
    final turn = stream.projectTurns().last;
    return (turn.userVisibility.includedInHistory ||
            stream.turnLinks.last.userMessageId == null) &&
        turn.assistantVisibility.includedInHistory &&
        turn.status != ChatTurnStatus.generating &&
        (turn.assistantText.isEmpty ||
            turn.replies.length < ChatTurn.maxReplies);
  }

  PersonaRepository? get personaRepository => _personas.repository;

  ChatSession? get currentSession => _catalog.current;
  String? get sessionId => currentSession?.id;
  CharacterCard? get character => currentSession?.character;
  String get opening => currentSession?.openingText ?? '';

  ChatSessionNote get sessionNote =>
      currentSession?.sessionNote ?? const ChatSessionNote();

  ChatStoryScript get storyScript =>
      currentSession?.storyScript ?? const ChatStoryScript.empty();

  /// Every persona the user has, for choosing one in this conversation.
  PersonaLibrary get personaLibrary => _personas.library;

  /// Who the user is in the current conversation, if anyone.
  Persona? get persona => currentSession?.persona;

  /// Whether the personas could not be read, so none can be chosen.
  bool get personasUnavailable => _personas.failed;
  final _draftChanges = ChatDraftChanges();

  /// 输入控制器沿用此只读订阅入口，生命周期由当前 ViewModel 管理。
  ValueListenable<String> get draftChanges => _draftChanges;

  String get draft =>
      (identical(currentSession, _nativeMessageWriteSession)
          ? _pendingNativeMessageDraft
          : null) ??
      currentSession?.draft ??
      _unselectedDraft;
  List<ChatTurn> get turns => List.unmodifiable(currentSession?.turns ?? []);
  List<ChatSession> get sessions => _catalog.sessions;
  bool get loading => _catalog.loading;
  bool get loadFailed => _catalog.loadFailed;
  bool get hasUnreadableRecords => _catalog.hasUnreadableRecords;
  bool get busy =>
      _attempt != null ||
      _pluginGeneration != null ||
      _cardGeneration != null ||
      _ruleGeneration != null;
  final ValueNotifier<List<String>> _nativeRuleNotices = ValueNotifier(
    const [],
  );
  String? _nativeRuleNoticeSessionId;
  ValueListenable<List<String>> get nativeRuleNotices => _nativeRuleNotices;
  String? get nativeRuleNoticeSessionId => _nativeRuleNoticeSessionId;


  bool get impersonating => _attempt?.isImpersonation == true;

  /// 请求已发出但尚未落盘生成中回合的准备阶段（如群聊选人、加载提示词/资源）。
  bool get preparingReply =>
      _attempt != null && !_attempt!.isImpersonation && _attempt!.turn == null;

  /// 普通发送刚点击、正式回合尚未安装前的临时用户消息投影；不改变持久消息流。
  ({String text, List<ChatImageAttachment> images})? get pendingSendPreview {
    final attempt = _attempt;
    final session = currentSession;
    if (attempt == null ||
        session == null ||
        !identical(attempt.session, session) ||
        attempt.mode != ChatGenerationMode.send ||
        attempt.assistantOnly ||
        attempt.existingUser != null ||
        attempt.turn != null) {
      return null;
    }
    return (text: attempt.text, images: attempt.images);
  }

  /// 当前主候选明确配置为非流式传输时为 true，供等待提示区分流式与非流式等待。
  bool get activeReplyNonStreaming =>
      _attempt != null &&
      !_attempt!.isImpersonation &&
      _attempt!.plan?.candidates.firstOrNull?.connection.streaming == false;

  /// 当前会话生成中且已有文本时的临时推理；结束、失败、停止或切换后为空。
  /// 接收有效推理增量时只通知监听者，不标脏或保存；达到累积上限后忽略后续增量。
  String? get generatingReasoning {
    final attempt = _attempt;
    if (attempt == null || !_current(attempt)) {
      return null;
    }
    final reasoning = attempt.reasoning;
    return reasoning.isEmpty ? null : reasoning;
  }

  bool get canSend =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      _catalog.ready &&
      !busy &&
      character != null &&
      (currentSession?.group == null ||
          (currentSession!.group!.speakers.isNotEmpty &&
              (currentSession!.group!.turnMode !=
                      ChatGroupTurnMode.modelPicks ||
                  currentSession!.group!.modelCandidates.isNotEmpty) &&
              (currentSession!.group!.turnMode != ChatGroupTurnMode.manual ||
                  currentSession!.group!.manualSpeaker != null))) &&
      !_persistence.isDeleting(sessionId!) &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_pluginGrantSaves.containsKey(sessionId);

  bool get canContinueLast {
    final current = currentSession;
    final stream = current?.messageStream;
    if (!canSend ||
        current == null ||
        stream == null ||
        stream.turnLinks.isEmpty) {
      return false;
    }
    final last = stream.projectTurns().last;
    return (last.userVisibility.includedInHistory ||
            stream.turnLinks.last.userMessageId == null) &&
        last.assistantVisibility.includedInHistory &&
        last.assistantText.isNotEmpty &&
        (last.status == ChatTurnStatus.complete ||
            last.status == ChatTurnStatus.truncated) &&
        last.assistantText.length < ChatMessageLimits.assistant;
  }

  bool get canImpersonate => canSend && character != null;
  ChatFailureKind? get failure => currentSession?.failure;
  ChatTurn? get retryableTurn {
    final stream = currentSession?.messageStream;
    if (stream == null || stream.turnLinks.isEmpty) return null;
    final last = stream.projectTurns().last;
    if ((!last.userVisibility.includedInHistory &&
            stream.turnLinks.last.userMessageId != null) ||
        !last.assistantVisibility.includedInHistory) {
      return null;
    }
    return switch (last.status) {
      ChatTurnStatus.failed ||
      ChatTurnStatus.stopped ||
      ChatTurnStatus.truncated => last,
      _ => null,
    };
  }

  bool get showRetryableStatus {
    final turn = retryableTurn;
    final id = sessionId;
    if (turn == null || id == null) return false;
    return !_eventLedger.isRetryDismissed(id, turn.id);
  }

  void dismissGenerationStatus() {
    final session = currentSession;
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        busy ||
        session == null) {
      return;
    }
    var changed = false;
    if (session.failure != null) {
      session.failure = null;
      _changed(session, immediate: true);
      changed = true;
    }
    final turn = retryableTurn;
    if (turn != null && _eventLedger.dismissRetryTurn(session.id, turn.id)) {
      changed = true;
    }
    if (changed) _notify();
  }

  Future<void> _load() async {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    final selectionAtLoad = ++_selectionEpoch;
    _settingsEpoch++;
    final pluginStopped = _cancelPluginGeneration();
    final cardStopped = _cancelCardGeneration();
    final ruleStopped = _cancelRuleGeneration();
    if (_settings._cancelMemorySummary() ||
        pluginStopped ||
        cardStopped ||
        ruleStopped) {
      _notify();
    }
    // An unreadable persona library does not hide the conversations; it is
    // reported when the user sends.
    await Future.wait([_catalog.load(), _personas.refresh()]);
    if (_disposed || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    if (_writesFrozen) {
      _loadNeedsApply = true;
      return;
    }
    await _applyLoadedSessions(selectionAtLoad);
  }

  Future<void> _applyLoadedSessions(int selectionAtLoad) async {
    if (selectionAtLoad != _selectionEpoch) {
      return;
    }
    if (!_catalog.ready) return;
    _personas.apply(sessions);
    for (final session in sessions) {
      _pluginGrants.remember(session);
      if (!_writesFrozen && session.dirty) {
        unawaited(_trackWrite(_persistence.save(session)));
      }
    }
    final initialCharacter = _pendingInitialCharacter;
    if (!_writesFrozen && !_retiredAfterRestore && initialCharacter != null) {
      _pendingInitialCharacter = null;
      // A selection made after loading became ready wins over the constructor hint.
      if (character == null && selectionAtLoad == _selectionEpoch) {
        await selectCharacter(initialCharacter);
      }
      return;
    }
    _restoreLatestSession(selectionAtLoad);
  }

  /// 冷启动未指定角色时打开最近更新的会话；只切换选中项，不写盘也不生成。
  void _restoreLatestSession(int selectionAtLoad) {
    if (_writesFrozen ||
        _retiredAfterRestore ||
        currentSession != null ||
        selectionAtLoad != _selectionEpoch) {
      return;
    }
    // 与会话列表同序：updatedAt 降序，同刻按 id 降序。
    for (final session in sessions) {
      if (_persistence.isDeleting(session.id)) continue;
      openSession(session.id);
      return;
    }
  }

  /// 仅合并回收站恢复的会话，不替换当前会话对象或重走启动加载。
  Future<bool> refreshRestoredSessions() {
    bool canApply() => !_disposed && !_writesFrozen && !_retiredAfterRestore;
    if (!canApply()) return Future<bool>.value(false);
    return _catalog.refreshRestoredSessions(
      canApply: canApply,
      onAdded: (session) => _personas.apply([session]),
    );
  }

  Future<void> loadSessions() {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return Future<void>.value();
    }
    final task = _load();
    late final Future<void> tracked;
    tracked = task.whenComplete(() => _catalogLoads.remove(tracked));
    _catalogLoads.add(tracked);
    return task;
  }

  /// 翻译所选消息，译文作为 assistant 消息插在原文之后；无可译内容时返回 null。
  ({ChatMessageTranslation job, Future<bool> done})? translateMessages(
    Iterable<String> recordIds,
    TranslationLanguage language, {
    void Function(String text)? onProgress,
  }) {
    final session = currentSession;
    final token = captureSettings();
    if (session == null || token == null || !canEditMessages) return null;
    final job = ChatMessageTranslation.prepare(session, recordIds, language);
    if (job == null) return null;
    bool current() =>
        isSettingsCurrent(token) && identical(currentSession, session);
    Future<bool> run() async {
      final text = await job.generate(
        connections: _connections,
        generation: _runner.repository,
        isCurrent: current,
        maxRequestBytes: _maxRequestBytes,
        tokenizerProvider: _tokenizerProvider,
        onProgress: onProgress,
      );
      final index = text == null
          ? null
          : ChatMessageTranslation.insertionIndex(
              session.messageStream,
              job.recordIds,
            );
      if (index == null || !current()) return false;
      await insertNativeMessage(
        session.id,
        NyxPluginMessage(
          id: '',
          role: ChatMessageRole.assistant.value,
          text: text!,
        ),
        beforeIndex: index,
        isCurrent: current,
      );
      return true;
    }

    // 备份与恢复等待翻译退出；失败交给调用方提示，不作为会话写入错误。
    final done = run();
    late final Future<void> tracked;
    tracked = done
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    return (job: job, done: done);
  }

  bool get canPreviewPrompt =>
      canChangeModel &&
      !personasUnavailable &&
      (draft.trim().isNotEmpty || draftImages.isNotEmpty);

  ChatPromptPreviewRequest? capturePromptPreview() =>
      _promptInputs.capturePromptPreview();

  bool isPromptPreviewCurrent(ChatPromptPreviewRequest request) =>
      _promptInputs.isPromptPreviewCurrent(request);

  void cancelPromptPreview(ChatPromptPreviewRequest request) =>
      _promptInputs.cancelPromptPreview(request);

  /// 立即废弃旧预览；宿主也会在页面构建时替换，因此延后通知监听者。
  void invalidateNativePluginInputs() =>
      _promptInputs.invalidateNativePluginInputs();

  Future<ChatPromptPreview?> previewCurrentRequest(
    ChatPromptPreviewRequest request,
  ) => _promptInputs.previewCurrentRequest(request);

  int get variableContentRevision => _variables.contentRevision;

  VariableSnapshot? readActiveVariableSnapshot(String chatId) {
    final token = captureSettings();
    if (token == null || token.sessionId != chatId) return null;
    return _variables.view(currentSession!).snapshot();
  }

  ChatCompatibilityVariables? readCompatibilityVariables(
    ChatSession session,
    Set<String> keys,
  ) {
    if (!identical(currentSession, session) || captureSettings() == null) {
      return null;
    }
    return _variables.view(session).compatibility(keys);
  }

  /// 通过当前会话的 guarded 写入路径发布脚本变量候选流。
  /// 候选流由调用方从捕获的旧版本构造；此处不预先修改 live session。
  Future<bool> saveSessionVariables(
    ChatSession session, {
    required ChatMessageStream stream,
    required int expectedRevision,
    required bool Function() isCurrent,
    bool evaluateVariableChangedRules = true,
  }) async {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !identical(currentSession, session) ||
        !identical(_catalog.find(session.id), session) ||
        session.revision != expectedRevision ||
        !canEditMessages ||
        !isCurrent()) {
      return false;
    }
    await _saveNativeStream(
      session.id,
      stream,
      isCurrent: () =>
          session.revision == expectedRevision &&
          identical(currentSession, session) &&
          isCurrent(),
    );
    if (evaluateVariableChangedRules) {
      unawaited(
        _evaluateNativeRuleEvent(
          session,
          RuleTriggerEvent.variableChanged,
          eventPayload: {
            'revision': session.revision,
            'sessionId': session.id,
          },
        ),
      );
    }
    return true;
  }

  /// 导出当前会话的独立版本化 NyxCard 状态（变量表 + 规则分支状态）JSON。
  String? exportCardStateJson() {
    final session = currentSession;
    if (_disposed || session == null) return null;
    return NyxCardStateTransferCodec.exportJson(session);
  }

  /// 严格校验并按会话 CAS 导入独立的 NyxCard 状态 JSON。
  Future<bool> importCardStateJson(String jsonText) async {
    final session = currentSession;
    if (_disposed ||
        session == null ||
        !canEditMessages ||
        captureSettings() == null) {
      return false;
    }
    final expectedRevision = session.revision;
    final updatedStream = NyxCardStateTransferCodec.applyImportJson(
      session,
      jsonText,
    );
    return saveSessionVariables(
      session,
      stream: updatedStream,
      expectedRevision: expectedRevision,
      evaluateVariableChangedRules: false,
      isCurrent: () =>
          !_disposed &&
          identical(currentSession, session) &&
          session.revision == expectedRevision,
    );
  }

  Future<void> refreshActiveVariables() async {
    final token = captureSettings();
    final session = currentSession;
    if (token == null || session == null) return;
    final character = session.promptCharacter;
    final refreshed = await _variables.refresh(
      session,
      isCurrent: () =>
          identical(currentSession, session) &&
          isSettingsCurrent(token) &&
          currentSession!.promptCharacter.id == character.id,
    );
    if (refreshed) _notify();
  }

  late final _streamingNotify = ChatStreamingNotifyThrottle(
    onEmit: notifyListeners,
    isDisposed: () => _disposed,
  );

  void _cancelStreamingNotify() => _streamingNotify.cancel();

  void _scheduleStreamingNotify() => _streamingNotify.schedule();

  void _notify({bool draftOnly = false}) {
    if (_disposed) return;
    _cancelStreamingNotify();
    final summary = _memorySummary;
    if (summary != null && !summary.isCurrent()) {
      _settings._cancelMemorySummary();
      draftOnly = false;
    }
    final plugin = _pluginGeneration;
    if (plugin != null && !plugin.isCurrent) {
      _cancelPluginGeneration();
      draftOnly = false;
    }
    final card = _cardGeneration;
    if (card != null && !card.isCurrent) {
      _cancelCardGeneration();
      draftOnly = false;
    }
    final rule = _ruleGeneration;
    if (rule != null && !rule.isCurrent) {
      _cancelRuleGeneration();
      draftOnly = false;
    }
    final session = currentSession;
    if (_tableSessionId != session?.id) {
      _tableSessionId = session?.id;
      unawaited(_tableChanges?.cancel());
      _tableChanges = session == null
          ? null
          : _tables?.watchChanges(session.id).listen((event) {
              if (_disposed || sessionId != session.id) return;
              _previewEpoch++;
              _notify();
              worldMap.notifyDatabaseChanged(session.id, event.tableId, event.revision);
            });
    }
    final recoverable = session != null &&
            _catalog.ready &&
            identical(_operationSession(session.id), session)
        ? session
        : null;
    if (!identical(_recoveredOpsSession, recoverable)) {
      _recoveredOpsSession = recoverable;
      _operationRecovery = null;
      _waitingForReplyProjection = false;
      if (recoverable != null && _sessionOperations != null) {
        _startOperationRecovery(recoverable);
      }
    }
    // 会话或群聊发言者变化后角色变量属于另一位成员，先清空再按新成员读取。
    if (_variables.sync(session)) unawaited(refreshActiveVariables());
    for (final source in _tableExtractionSources.toList()) {
      source.refresh();
    }
    _draftChanges.publish(draft);
    if (!draftOnly) notifyListeners();
    _scheduleSessionBackgroundWork();
  }

  void _scheduleSessionBackgroundWork() {
    if (_disposed || _writesFrozen || _operationRecovery != null) return;
    autoSummary.schedule();
    compaction.schedule();
    worldMap.scheduleIfSilent();
  }

  void setDraft(String value) {
    final previous = draft;
    // 提示词预览入口只依赖草稿是否为空，正文变化只通知输入区。
    final draftOnly = previous.trim().isEmpty == value.trim().isEmpty;
    // Native message publication keeps the persisted owner revision frozen,
    // but typing remains visible and is applied only to this captured session.
    if (_nativeMessageWriteSession != null &&
        identical(currentSession, _nativeMessageWriteSession) &&
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready) {
      if (value != previous) {
        _pendingNativeMessageDraft = value;
        _notify(draftOnly: draftOnly);
      }
      return;
    }
    if (_committingCardScript ||
        _disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        value == previous ||
        (sessionId != null && _persistence.isDeleting(sessionId!))) {
      return;
    }
    final session = currentSession;
    if (session == null) {
      _unselectedDraft = value;
    } else {
      session.draft = value;
      session.draftRevision++;
      session.restoredTurnId = null;
      _changed(session);
    }
    _notify(draftOnly: draftOnly);
  }


  late final _branches = ChatBranchController(
    currentSession: () => currentSession,
    isMessageCurrent: isMessageCurrent,
    nextId: _catalog.nextId,
    accept: (token, snapshot, {required int expectedRevision}) =>
        _acceptNewSession(
          token,
          snapshot,
          expectedRevision: expectedRevision,
          useLatestCharacter: false,
        ),
  );

  bool canForkMessage(ChatMessageTarget target) =>
      _branches.canForkMessage(target);

  final _reconcilingSessionRegexIds = <String>{};
  final _deferredPresentation = ChatDeferredPresentationStore();

  ChatMessageStream? deferredPresentationStream(String? sessionId) =>
      _deferredPresentation.streamFor(sessionId);

  bool isSandboxProjectionHeld(String? sessionId) =>
      _deferredPresentation.isSandboxProjectionHeld(sessionId);

  void _recordDeferredPluginPresentation(
    String sessionId,
    ChatMessageStream before,
    PluginConversationPlan plan,
  ) => _deferredPresentation.record(sessionId, before, plan);

  void _clearDeferredPresentation(String? sessionId) =>
      _deferredPresentation.clear(sessionId);


  @override
  void pauseForBackup() {
    if (_retiredAfterRestore || _backupWritesFrozen) {
      return;
    }
    // 冻结前落定已接收的末批；冻结后的写入仍由备份排空负责。
    _generation._settleImpersonationDraft(persist: false);
    _backupWritesFrozen = true;
    _drainWriteFailed = false;
    _settingsEpoch++;
    _selectionEpoch++;
    _generationEpoch++;
    _persistence.pauseForBackup();
    _generation._stopAll(notify: false, persist: false);
    _settings._cancelMemorySummary();
    worldMap.cancel();
    _recoveredOpsSession = null;
    _operationRecovery = null;
    _waitingForReplyProjection = false;
    _notifyOutsideBuild();
  }

  @override
  Future<void> drainForBackup() async {
    if (!_backupWritesFrozen || _retiredAfterRestore) {
      return;
    }
    var generationFailed = false;
    try {
      while (_generationTasks.isNotEmpty) {
        final pending = List<Future<void>>.of(_generationTasks);
        await Future.wait(pending);
        _generationTasks.removeAll(pending);
      }
    } catch (_) {
      generationFailed = true;
    }
    final saved = await _settings._flush(forBackup: true);
    if (generationFailed || !saved || !_catalog.ready) {
      throw StateError('Chat session writes did not drain');
    }
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_disposed || _retiredAfterRestore) {
      return;
    }
    _persistence.resumeAfterBackup();
    _backupWritesFrozen = false;
    if (_loadNeedsApply && _catalog.ready) {
      // A replacement may be registered before its cold load finishes. Finish
      // that accepted load only after release, without rereading or writing
      // through the retired instance. The root still isolates interaction here.
      _loadNeedsApply = false;
      await _applyLoadedSessions(_selectionEpoch);
      if (!await _settings._flush()) {
        throw StateError('Chat session initialization did not resume');
      }
    }
    _notifyOutsideBuild();
  }

  @override
  void retireAfterRestore() {
    _backupWritesFrozen = true;
    _retiredAfterRestore = true;
    _settingsEpoch++;
    _selectionEpoch++;
    _generationEpoch++;
    _persistence.retireAfterRestore();
    _generation._stopAll(notify: false, persist: false);
    _settings._cancelMemorySummary();
    worldMap.cancel();
    _notifyOutsideBuild();
  }

  void _notifyOutsideBuild() {
    if (_disposed) return;
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
        scheduler.addPostFrameCallback((_) {
          if (!_disposed) _notify();
        });
        return;
      }
    } on AssertionError {
      // 纯 Dart 环境未初始化 SchedulerBinding 时直接同步通知。
    }
    _notify();
  }

  @override
  void dispose() {
    if (_disposeStarted) {
      return;
    }
    _generation._settleImpersonationDraft();
    _disposeStarted = true;
    _disposed = true;
    _pluginGrants.dispose();
    _cancelStreamingNotify();
    for (final source in _tableExtractionSources.toList()) {
      source.dispose();
    }
    _tableExtractionSources.clear();
    _deferredPresentation.clearAll();
    for (final cancel in _nativeRawOperations.toList()) {
      cancel();
    }
    _previewEpoch++;
    unawaited(_resourcePreviewChanges?.cancel());
    unawaited(_tableChanges?.cancel());
    _settings._cancelMemorySummary();
    _generation._stopAll(
      notify: false,
      persist: !_writesFrozen && !_retiredAfterRestore,
    );
    _catalog.dispose();
    _persistence.dispose(
      sessions.where(
        (session) =>
            !_acceptanceSaves.containsKey(session.id) &&
            !_pluginGrantSaves.containsKey(session.id),
      ),
      flushOnDispose: !_writesFrozen && !_retiredAfterRestore,
    );
    _draftChanges.dispose();
    autoSummary.dispose();
    compaction.dispose();
    worldMap.dispose();
    _nativeRuleNotices.dispose();
    super.dispose();
  }
}
