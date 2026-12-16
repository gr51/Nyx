// 协调会话、替代回复与可取消生成，支持备份冻结排空和恢复后旧实例退役。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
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

import 'package:nyx/features/plugins/domain/services/plugin_model_generation_repository.dart';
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
import 'package:nyx/features/chat_resources/data/services/native_character_resources.dart';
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
import 'package:nyx/features/memory/domain/services/chat_memory_recall.dart';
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
import '../../domain/services/chat_card_structural_plan.dart';
import '../../domain/services/chat_message_editor.dart';
import '../../domain/services/chat_message_stream_record_replacement.dart';
import '../../domain/services/plugin_conversation_mutation.dart';
import '../../domain/services/reply_variable_projection.dart';
import 'chat_branch_controller.dart';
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

/// 输入控制器只订阅草稿值；不暴露可写通知器，也不转发其他会话通知。
final class _ChatDraftChanges implements ValueListenable<String> {
  final _notifier = ValueNotifier<String>('');

  @override
  String get value => _notifier.value;

  void publish(String draft) {
    // ValueNotifier 按字符串值去重，保存、推理和资源刷新不会唤醒输入控制器。
    _notifier.value = draft;
  }

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _notifier.removeListener(listener);

  void dispose() => _notifier.dispose();
}

final class ChatViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner, ChatSessionReadSource {
  ChatViewModel({
    required this._connections,
    required ChatGenerationRepository generation,
    required ChatSessionRepository sessions,
    PluginPackageRepository? pluginPackages,
    Future<List<ChatPluginGrant>?> Function(List<PluginInstallation>)?
    selectDefaultPlugins,
    CharacterCard? initialCharacter,
    this._characters,
    this.resources,
    RegexMatcher? regexMatcher,
    PersonaRepository? personas,
    this._memory,
    this._memoryVectors,
    this._tables,
    this._rules,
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
       _personas = ChatPersonaBinding(personas),
       _selectDefaultPlugins = selectDefaultPlugins {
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
  late final _messageEditor = _ChatMessageEditor(this);
  late final _settings = _ChatSessionSettingsController(this);

  void stop() => _generation.stop();

  Future<bool> setGroup(
    ChatSessionSettingsToken token,
    ChatGroup? value, {
    required ChatGroup? expected,
  }) => _settings.setGroup(token, value, expected: expected);

  Future<bool> selectGroupSpeaker(String id) =>
      _settings.selectGroupSpeaker(id);

  Future<bool> setSessionNote(
    ChatSessionSettingsToken token,
    ChatSessionNote value, {
    ChatSessionNote? expected,
  }) => _settings.setSessionNote(token, value, expected: expected);

  Future<bool> setStoryScript(
    ChatSessionSettingsToken token,
    ChatStoryScript value, {
    ChatStoryScript? expected,
  }) => _settings.setStoryScript(token, value, expected: expected);

  Future<bool> setCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required ChatCharacterOverrides expected,
  }) => _settings.setCharacterOverrides(token, value, expected: expected);

  Future<bool> setSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required ChatSamplingOverrides expected,
  }) => _settings.setSamplingOverrides(token, value, expected: expected);

  bool setWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value,
  ) => _settings.setWorldbookSettings(token, value);

  /// 脚本只修改当前会话资源选择，受相同的持久化、租约与 CAS 保护。
  Future<int> commitCardResourceSelection(
    ChatSessionSettingsToken token,
    ChatResourceSelection value, {
    required int expectedRevision,
    required bool Function() isCurrent,
    void Function(int committedSessionRevision)? onCommitted,
  }) => _settings.commitCardResourceSelection(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
    onCommitted: onCommitted,
  );

  /// 脚本扫描设置采用租约与会话 CAS，保存完成后再发布。
  Future<int> commitCardWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) => _settings.commitCardWorldbookSettings(
    token,
    value,
    expectedRevision: expectedRevision,
    isCurrent: isCurrent,
  );

  bool selectOpening(ChatSessionSettingsToken token, int index) =>
      _settings.selectOpening(token, index);

  bool setResources(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) => _settings.setResources(token, value);

  bool setPersona(ChatSessionSettingsToken token, String? personaId) =>
      _settings.setPersona(token, personaId);

  bool setModelTarget(ChatSessionSettingsToken token, ModelTarget? target) =>
      _settings.setModelTarget(token, target);

  bool get canChangeAppearance => _settings.canChangeAppearance;

  Future<bool> setAppearance(
    ChatSessionSettingsToken token,
    ChatAppearanceOverrides? overrides,
  ) => _settings.setAppearance(token, overrides);

  bool canGenerateMemorySummary(ChatSessionSettingsToken token) =>
      _settings.canGenerateMemorySummary(token);

  MemorySummaryOperation? startMemorySummary(
    ChatSessionSettingsToken token, {
    bool background = false,
  }) => _settings.startMemorySummary(token, background: background);

  Future<bool> setPluginGrants(
    ChatSessionSettingsToken token,
    Iterable<ChatPluginGrant> values, {
    bool nativeCardRuleAuthorization = false,
  }) => _settings.setPluginGrants(
    token,
    values,
    nativeCardRuleAuthorization: nativeCardRuleAuthorization,
  );

  Future<bool> retrySave([String? id]) => _settings.retrySave(id);

  Future<bool> flush() => _settings.flush();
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
    persist: (session) {
      _changed(session);
      return _trackWrite(_persistence.save(session));
    },
  );
  late final compaction = ChatCompactionScheduler(
    connections: _connections,
    generation: _runner.repository,
    resources: resources,
    memory: _memory,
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
  final Map<String, int> _turnEventSerialBySession = {};
  final Map<String, String?> _turnEventIdBySession = {};
  final Map<String, int> _completedReplySerialBySession = {};
  final Map<String, String?> _completedReplyTurnIdBySession = {};
  final Map<String, ({int serial, String? messageId, String? turnId, String part})>
      _editedMessageEventBySession = {};
  final Map<
    String,
    ({int serial, String? messageId, String? turnId, String part, int count})
  >
      _deletedMessageEventBySession = {};
  final Map<String, ({int serial, String? turnId})>
      _cancelledGenerationEventBySession = {};
  final Map<String, ({int serial, String? turnId, int swipeIndex})>
      _regeneratedReplyEventBySession = {};
  final Map<String, String> _dismissedRetryTurnBySession = {};

  /// 每次用户回合落盘成功后递增，供只读观察者区分“已保存”和“刚显示”。
  int get acceptedTurnSerial {
    final id = sessionId;
    return id == null ? 0 : (_turnEventSerialBySession[id] ?? 0);
  }

  String? get acceptedTurnId {
    final id = sessionId;
    return id == null ? null : _turnEventIdBySession[id];
  }

  /// 当前会话成功完成的回复序号；每个有效 complete attempt 恰好递增一次。
  int get completedReplySerial {
    final id = sessionId;
    return id == null ? 0 : (_completedReplySerialBySession[id] ?? 0);
  }

  /// 当前会话最近成功完成的回复所属 turn；尚无事件时为 null。
  String? get completedReplyTurnId {
    final id = sessionId;
    return id == null ? null : _completedReplyTurnIdBySession[id];
  }

  /// 最近一次消息编辑事件；供会话宿主向插件发布 `chat.message.edited`。
  ({int serial, String? messageId, String? turnId, String part})?
  get editedMessageEvent {
    final id = sessionId;
    return id == null ? null : _editedMessageEventBySession[id];
  }

  /// 最近一次消息或候选删除事件；供会话宿主发布 `chat.message.deleted`。
  ({int serial, String? messageId, String? turnId, String part, int count})?
  get deletedMessageEvent {
    final id = sessionId;
    return id == null ? null : _deletedMessageEventBySession[id];
  }

  /// 最近一次取消生成事件；供会话宿主发布 `chat.generation.cancelled`。
  ({int serial, String? turnId})? get cancelledGenerationEvent {
    final id = sessionId;
    return id == null ? null : _cancelledGenerationEventBySession[id];
  }

  /// 最近一次重生成完成事件；供会话宿主发布 `chat.reply.regenerated`。
  ({int serial, String? turnId, int swipeIndex})? get regeneratedReplyEvent {
    final id = sessionId;
    return id == null ? null : _regeneratedReplyEventBySession[id];
  }

  void _recordMessageEdited(
    String id, {
    String? messageId,
    String? turnId,
    required String part,
  }) {
    final next = (_editedMessageEventBySession[id]?.serial ?? 0) + 1;
    _editedMessageEventBySession[id] = (
      serial: next,
      messageId: messageId,
      turnId: turnId,
      part: part,
    );
  }

  void _recordMessageDeleted(
    String id, {
    String? messageId,
    String? turnId,
    required String part,
    int count = 1,
  }) {
    final next = (_deletedMessageEventBySession[id]?.serial ?? 0) + 1;
    _deletedMessageEventBySession[id] = (
      serial: next,
      messageId: messageId,
      turnId: turnId,
      part: part,
      count: count,
    );
  }

  void _recordGenerationCancelled(String id, {String? turnId}) {
    final next = (_cancelledGenerationEventBySession[id]?.serial ?? 0) + 1;
    _cancelledGenerationEventBySession[id] = (serial: next, turnId: turnId);
  }

  void _recordReplyRegenerated(
    String id, {
    String? turnId,
    required int swipeIndex,
  }) {
    final next = (_regeneratedReplyEventBySession[id]?.serial ?? 0) + 1;
    _regeneratedReplyEventBySession[id] = (
      serial: next,
      turnId: turnId,
      swipeIndex: swipeIndex,
    );
  }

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
      _catalog.remove(session);
      _persistence.finishDeletion(id);
      _notify();
    }
    return true;
  }

  Future<void> _deleteSessionMemory(String sessionId) async {
    final memory = _memory;
    await Future.wait<void>([
      if (memory is SessionMemoryDeletion)
        (memory as SessionMemoryDeletion).deleteSessionMemory(sessionId),
      if (_memoryVectors != null) _memoryVectors.deleteSession(sessionId),
    ]);
  }

  bool get canEditMessages => canChangeModel;

  ChatMessageTarget? captureMessage(ChatMessagePart part, [String? turnId]) =>
      _messageEditor.captureMessage(part, turnId);

  bool isMessageCurrent(ChatMessageTarget target) =>
      _messageEditor.isMessageCurrent(target);

  bool setMessageVisibility(
    ChatMessageTarget target,
    ChatMessageVisibility value,
  ) => _messageEditor.setMessageVisibility(target, value);

  /// Applies captured targets together with one session revision and save.
  Future<bool> applyBatchVisibility(
    List<ChatMessageTarget> targets,
    ChatMessageVisibility visibility,
  ) => _messageEditor.applyBatchVisibility(targets, visibility);

  ChatMessageEdit? captureMessageEdit(ChatMessagePart part, [String? turnId]) =>
      _messageEditor.captureMessageEdit(part, turnId);

  Future<ChatMessageEditResult> saveMessageEdit(
    ChatMessageEdit edit,
    String text,
  ) => _messageEditor.saveMessageEdit(edit, text);

  bool canSelectReply(String turnId) => _messageEditor.canSelectReply(turnId);

  bool selectReply(String turnId, int index) =>
      _messageEditor.selectReply(turnId, index);

  bool canDeleteReply(ChatMessageTarget target) =>
      _messageEditor.canDeleteReply(target);

  bool deleteReply(ChatMessageTarget target) =>
      _messageEditor.deleteReply(target);

  bool get canChangeOpening =>
      canChangeModel &&
      currentSession!.messageStream.turnLinks.isEmpty &&
      currentSession!.openingVisibility != ChatMessageVisibility.deleted &&
      currentSession!.openingChoices.length > 1;

  Future<Map<String, Object?>> readVariableScope(NyxVariableScope scope) async {
    final session = currentSession;
    if (session == null) throw StateError('当前没有聊天会话');
    final VariableSnapshot snapshot;
    final VariableAddress address;
    switch (scope) {
      case NyxVariableScope.global:
        final global = _variables.reader.global;
        if (global == null) throw StateError('当前聊天未提供全局变量持久化仓库');
        snapshot = await global.load();
        address = VariableAddress.global();
      case NyxVariableScope.character:
        final characters = _variables.reader.characters;
        final character = session.promptCharacter;
        if (characters == null || !character.isLibraryManaged) {
          throw StateError('当前角色没有变量持久化仓库');
        }
        final owner = await characters.openVariableOwner(character.id);
        snapshot = await owner.load();
        address = VariableAddress.character(character.id);
      default:
        throw ArgumentError.value(scope, 'scope', '不是共享变量作用域');
    }
    if (!identical(currentSession, session)) throw StateError('当前会话身份已失效');
    return snapshot.values[address]?.entries ?? const {};
  }

  /// 冻结整表替换参数，并与函数式更新共用原文档的 CAS 边界。
  Future<int?> replaceSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> values, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final safe = VariableValues(values).entries;
    return mutateSharedPluginVariableScope(
      sessionId,
      scope,
      (_) => safe,
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// 基于同一份快照同步变换并提交 CAS；冲突时拒绝，不重放回调。
  Future<int?> mutateSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        session.id != sessionId ||
        !canManageSession(sessionId) ||
        !isCurrent()) {
      throw StateError('当前会话身份已失效');
    }
    final global = _variables.reader.global;
    if (global == null) throw StateError('当前聊天未提供共享变量持久化仓库');
    final lease = VariableWriteLease();
    bool valid() =>
        isCurrent() &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        canManageSession(sessionId);
    void checkLease() {
      if (!valid()) lease.revoke();
    }

    void requireLease() {
      checkLease();
      if (!lease.isActive) throw StateError('当前会话身份已失效');
    }

    VariableValues transform(
      VariableSnapshot snapshot,
      VariableAddress address,
    ) {
      requireLease();
      Object? copy(Object? value) => switch (value) {
        Map<String, Object?>() => {
          for (final entry in value.entries) entry.key: copy(entry.value),
        },
        List<Object?>() => value.map(copy).toList(),
        _ => value,
      };
      final entries = snapshot.values[address]?.entries ?? const {};
      final current = <String, Object?>{
        for (final entry in entries.entries) entry.key: copy(entry.value),
      };
      final result = VariableValues(mutate(current));
      requireLease();
      return result;
    }

    addListener(checkLease);
    unawaited(revoked.then((_) => lease.revoke()));
    int? committedRevision;
    try {
      if (scope == NyxVariableScope.global) {
        final snapshot = await global.load();
        final address = VariableAddress.global();
        final operation = VariableWriteOperation.issue(
          expectedRevision: snapshot.revision,
          address: address,
          values: transform(snapshot, address),
        );
        final revision = committedRevision = await _trackWrite(
          global.writeLeased(
            expectedRevision: snapshot.revision,
            operation: operation,
            lease: lease,
          ),
        );
        if (revision == null) throw StateError('全局变量已变化，请重试');
      } else if (scope == NyxVariableScope.character) {
        final repository = _variables.reader.characters;
        final character = session.promptCharacter;
        if (repository == null || !character.isLibraryManaged) {
          throw StateError('当前角色没有变量持久化仓库');
        }
        final binding = await VariableWriteAdapter.open(
          global: global,
          characterId: character.id,
          chatId: sessionId,
          lease: lease,
          characterOwner: await repository.openVariableOwner(character.id),
        );
        final address = VariableAddress.character(character.id);
        final operation = VariableWriteOperation.issue(
          expectedRevision: binding.snapshot.revision,
          address: address,
          values: transform(binding.snapshot, address),
        );
        final revision = committedRevision = await _trackWrite(
          binding.write(
            expectedRevision: binding.snapshot.revision,
            operation: operation,
          ),
        );
        if (revision == null) throw StateError('角色变量已变化，请重试');
      } else {
        throw ArgumentError.value(scope, 'scope', '不是共享变量作用域');
      }
      requireLease();
      await refreshActiveVariables();
      requireLease();
      invalidateNativePluginInputs();
      return committedRevision;
    } finally {
      removeListener(checkLease);
      lease.revoke();
    }
  }

  Future<void> saveNativeResourceOverrides(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) async {
    if (!isSettingsCurrent(token) || !canChangeResources) {
      throw StateError('当前会话暂时无法修改资源');
    }
    final session = currentSession!;
    if (session.resources == value) return;
    session.resources = value;
    session.changed(DateTime.now().toUtc());
    if (!await _trackWrite(_persistence.save(session))) {
      throw StateError('无法保存当前会话资源覆盖');
    }
  }

  final _detachedSessionWrites = <String>{};

  /// 发布已成功后，租约失效只阻止确认，不跳过原会话与磁盘结果的同步。
  bool _canAcknowledgeWrite(bool Function() current) {
    try {
      return current();
    } on Object {
      // 准入检查可能抛错；磁盘既已提交，异常同样只能拒绝 ACK，不能跳过同步。
      return false;
    }
  }


  PluginScopedGenerationRepository _pluginGenerationRepository(
    PluginGenerationAuthorization authorization,
  ) => PluginScopedGenerationRepository(
    delegate: _runner.repository,
    scope: PluginModelGenerationScope.authorized(authorization),
  );


  Stream<ChatGenerationEvent> streamNativeRawDetailed(
    String sessionId,
    NyxRawGenerationRequest request, {
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async* {
    final session = currentSession;
    final aborted = Completer<bool>();
    var active = true;
    void Function()? cancelGeneration;
    bool valid() =>
        active &&
        authorization.isCurrent &&
        authorization.scope.sessionId == sessionId &&
        isSettingsCurrent(token) &&
        canChangeModel &&
        _memorySummary == null &&
        _pluginGenerationWork == null &&
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        isCurrent() &&
        identical(currentSession, session) &&
        session?.id == sessionId &&
        !(request.cancellationToken?.isCancelled ?? false);
    void abort() {
      if (!active) return;
      authorization.close();
      if (!aborted.isCompleted) aborted.complete(false);
      cancelGeneration?.call();
    }

    void check() {
      if (!valid()) abort();
    }

    void requireCurrent() {
      if (!valid() || aborted.isCompleted) throw StateError('原始生成已取消或租约失效');
    }

    requireCurrent();
    if (_nativeRawOperations.isNotEmpty) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
    addListener(check);
    _nativeRawOperations.add(abort);
    void Function()? revoke = abort;
    unawaited(revoked.then((_) => revoke?.call()));
    unawaited(
      request.cancellationToken?.whenCancelled.then((_) => revoke?.call()),
    );
    StreamIterator<ChatGenerationEvent>? iterator;
    try {
      final configuration = await _modelSelection.loadConfiguration();
      if (!valid() || aborted.isCompleted) return;
      final target = _modelSelection.decisionTarget(configuration, session!);
      final identity = request.conversationIdentity;
      final pinned = identity == null
          ? null
          : _nativeRawConversations[identity];
      if (pinned != null &&
          (pinned.sessionId != sessionId ||
              pinned.revision != configuration.revision ||
              pinned.target != target)) {
        throw StateError('工具对话的模型连接已变化');
      }
      final connection =
          pinned?.connection ??
          _modelSelection
              .allocate(configuration, session: session, target: target)
              ?.plan
              .candidates
              .firstOrNull
              ?.connection;
      if (connection == null) throw StateError('当前会话未配置可用模型');
      if (identity != null && pinned == null) {
        _nativeRawConversations[identity] = (
          sessionId: sessionId,
          revision: configuration.revision,
          target: target,
          connection: connection,
        );
      }
      // 生成对象在构造时读取调用链用途，同步包裹即可计入插件用量。
      final repository = _pluginGenerationRepository(authorization);
      final messages = [
        if (request.systemPrompt != null)
          ChatMessage(
            role: ChatMessageRole.system,
            content: request.systemPrompt!,
          ),
        for (final message in request.messages)
          ChatMessage(
            role: ChatMessageRole.values.byName(message.role),
            content: message.text,
            toolCalls: message.toolCalls,
            toolCallId: message.toolCallId,
            toolName: message.toolName,
            providerParts: message.providerParts,
          ),
      ];
      final sampling = SamplingParameters(maxTokens: request.maxTokens);
      final generation = runWithUsagePurpose(
        UsagePurpose.plugin,
        () => request.options.isEmpty
            ? repository.generate(
                connection: connection,
                messages: messages,
                sampling: sampling,
              )
            : repository.generateDetailed(
                connection: connection,
                messages: messages,
                sampling: sampling,
                options: request.options,
              ),
      );
      cancelGeneration = generation.cancel;
      iterator = StreamIterator(generation.events);
      while (true) {
        if (!valid() || aborted.isCompleted) return;
        final moved = await Future.any([iterator.moveNext(), aborted.future]);
        if (!valid() || aborted.isCompleted) return;
        if (!moved) return;
        yield iterator.current;
        if (iterator.current is ChatCompleted) return;
      }
    } on ChatFailure {
      rethrow;
    } catch (_) {
      // 原始生成只返回公开失败分类，底层连接异常不得带出凭据或响应正文。
      throw const ChatFailure(ChatFailureKind.request);
    } finally {
      revoke = null;
      active = false;
      authorization.close();
      _nativeRawOperations.remove(abort);
      removeListener(check);
      cancelGeneration?.call();
      await iterator?.cancel();
    }
  }

  bool isPluginGrantActive(
    ChatSessionSettingsToken token,
    ChatPluginGrant grant,
  ) =>
      isSettingsCurrent(token) &&
      _pluginGrants.isActive(currentSession!, grant);

  bool canStartPluginGeneration(
    ChatSessionSettingsToken token,
    ChatPluginGrant grant,
  ) =>
      grant.capabilities.contains('chat.generate') &&
      isPluginGrantActive(token, grant) &&
      canChangeModel &&
      _memorySummary == null &&
      _pluginGenerationWork == null;

  /// 兼容旧调用签名；缺少宿主签发凭据时准入返回 null，不创建生成尝试。
  ChatPluginGenerationOperation? startPluginGeneration({
    PluginGenerationAuthorization? authorization,
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) => _startPluginGeneration(
    authorization: authorization,
    token: token,
    grant: grant,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: rawMessages,
    maxChatHistory: maxChatHistory,
    isRendererCurrent: isRendererCurrent,
    onDelta: onDelta,
  );

  /// 受信任的原生插件入口与脚本生成共用保存屏障、配额及可取消生成管线。
  /// 调用方提供真实发布身份，授权和当前渲染租约必须同时有效。
  ChatPluginGenerationOperation? startNativePluginGeneration({
    required NyxPluginRelease release,
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required String input,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
  }) {
    if (authorization.scope.pluginId != release.manifest.id ||
        authorization.scope.digest != release.digest) {
      return null;
    }
    return _startPluginGeneration(
      authorization: authorization,
      token: token,
      expectedRevision: expectedRevision,
      input: input,
      maxChatHistory: maxChatHistory,
      isRendererCurrent: isRendererCurrent,
    );
  }

  /// 保留旧表格调用入口；新原生插件使用带发布身份的通用入口。
  ChatPluginGenerationOperation? startBuiltinTableGeneration({
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required String input,
    required bool Function() isRendererCurrent,
  }) => _startPluginGeneration(
    authorization: authorization,
    token: token,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: [ChatMessage(role: ChatMessageRole.user, content: input)],
    isRendererCurrent: isRendererCurrent,
  );

  ChatPluginGenerationOperation? _startPluginGeneration({
    required PluginGenerationAuthorization? authorization,
    required ChatSessionSettingsToken token,
    ChatPluginGrant? grant,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) {
    final session = currentSession;
    final canGenerate = grant == null
        ? isSettingsCurrent(token) &&
              canChangeModel &&
              _memorySummary == null &&
              _pluginGenerationWork == null
        : canStartPluginGeneration(token, grant);
    if (session == null ||
        authorization == null ||
        !authorization.isCurrent ||
        authorization.scope.sessionId != session.id ||
        (grant != null &&
            (authorization.scope.pluginId != grant.id ||
                authorization.scope.digest != grant.digest)) ||
        _nativeRawOperations.isNotEmpty ||
        (grant != null && session.revision != expectedRevision) ||
        !canGenerate ||
        !isRendererCurrent()) {
      return null;
    }
    final List<ChatMessage>? raw;
    try {
      raw = rawMessages == null
          ? null
          : ChatAuxiliaryGeneration.freezeRawMessages(rawMessages);
    } on ChatFailure catch (failure) {
      return ChatPluginGenerationOperation(
        result: Future<String>.error(failure),
        cancel: () {},
      );
    }
    late final ChatAuxiliaryGeneration job;
    bool authorityCurrent() =>
        authorization.isCurrent &&
        identical(currentSession, session) &&
        (grant == null
            ? isSettingsCurrent(token)
            : isPluginGrantActive(token, grant)) &&
        isRendererCurrent();
    bool current() => identical(_pluginGeneration, job) && authorityCurrent();
    job = ChatAuxiliaryGeneration(
      revision: expectedRevision,
      repository: _pluginGenerationRepository(authorization),
      isAuthorized: current,
      flush: () async =>
          session.dirty ? await _saveStable(session) : !session.saveFailed,
      prepare: () => _generation._prepareAuxiliaryGeneration(
        session,
        revision: expectedRevision,
        input: input,
        raw: raw,
        maxChatHistory: maxChatHistory,
        isCurrent: current,
      ),
      rawMessages: raw,
    );
    _pluginGeneration = job;
    _generationEpoch++;
    final work = Future<String>.microtask(() => job.run(onDelta: onDelta));
    _pluginGenerationWork = work;
    void releaseWork() {
      if (identical(_pluginGenerationWork, work)) _pluginGenerationWork = null;
    }

    unawaited(
      work.then<void>(
        (_) => releaseWork(),
        onError: (Object _) {
          releaseWork();
        },
      ),
    );
    final result = job
        .settle(work)
        .whenComplete(() {
          if (identical(_pluginGeneration, job)) {
            _pluginGeneration = null;
            _notify();
          }
        })
        .then((text) {
          if (job.isCancelled || !authorityCurrent()) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          return text;
        });
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    _notify();
    return ChatPluginGenerationOperation(
      result: result,
      cancel: () {
        if (identical(_pluginGeneration, job) && _cancelPluginGeneration()) {
          _notify();
        }
      },
    );
  }

  bool _cancelPluginGeneration() {
    final job = _pluginGeneration;
    if (job == null) return false;
    _pluginGeneration = null;
    job.cancel();
    return true;
  }

  /// Call from trusted application code only, after approval of this exact
  /// request. Exactly one of [input] (preset) and [rawMessages] is required.
  /// The source check must become false synchronously on loss of authority;
  /// [sourceRevoked] also wakes work blocked in a save, route read or transport.
  ChatCardGenerationAuthorization? authorizeCardGeneration({
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required DateTime deadline,
    required bool Function() isSourceCurrent,
    required Future<void> sourceRevoked,
    String? input,
    List<ChatMessage>? rawMessages,
    List<ChatPromptInjection> injectedPrompts = const [],
  }) {
    final session = currentSession;
    if (session == null ||
        !isSettingsCurrent(token) ||
        session.revision != expectedRevision ||
        !deadline.isAfter(DateTime.now())) {
      return null;
    }
    if ((input == null) == (rawMessages == null)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    List<ChatMessage>? raw;
    if (rawMessages != null) {
      raw = ChatAuxiliaryGeneration.freezeRawMessages(rawMessages);
    } else {
      ChatGenerationPromptPlanner.contentBytes(input!);
    }
    final authorization = ChatCardGenerationAuthorization._(
      owner: this,
      session: session,
      token: token,
      revision: expectedRevision,
      deadline: deadline,
      isSourceCurrent: isSourceCurrent,
      sourceRevoked: sourceRevoked,
      input: input ?? '',
      rawMessages: raw,
      injectedPrompts: List.unmodifiable(injectedPrompts),
    );
    if (authorization._isCurrent) return authorization;
    authorization.revoke();
    return null;
  }

  ChatCardGenerationOperation? startCardGeneration(
    ChatCardGenerationAuthorization authorization,
  ) {
    if (!identical(authorization._owner, this) ||
        authorization._claimed ||
        !authorization._isCurrent ||
        !canChangeModel ||
        _memorySummary != null ||
        _cardGenerationWork != null) {
      return null;
    }
    authorization._claimed = true;
    final session = authorization._session;
    final revision = authorization._revision;
    final raw = authorization._rawMessages;
    final injected = authorization._injectedPrompts;
    late final ChatAuxiliaryGeneration job;
    bool current() =>
        identical(_cardGeneration, job) && authorization._isCurrent;
    job = ChatAuxiliaryGeneration(
      repository: _runner.repository,
      revision: revision,
      isAuthorized: current,
      flush: () async {
        if (session.dirty && !await _saveStable(session)) return false;
        return !session.dirty && !session.saveFailed;
      },
      prepare: () => _generation._prepareAuxiliaryGeneration(
        session,
        revision: revision,
        input: authorization._input,
        raw: raw,
        isCurrent: current,
      ),
      rawMessages: raw,
      injects: injected,
    );
    _cardGeneration = job;
    authorization._watch(() {
      if (identical(_cardGeneration, job) && _cancelCardGeneration()) {
        _notify();
      }
    });
    // 保留准备槽直到实际异步读取结束，避免连续取消堆积脱离控制的读取。
    // 已排队的保存仍由正常写入跟踪负责，备份无需等待已撤销的只读准备。
    final work = Future<String>.microtask(job.run);
    _cardGenerationWork = work;
    void releaseWork() {
      if (identical(_cardGenerationWork, work)) _cardGenerationWork = null;
    }

    unawaited(
      work.then<void>(
        (_) => releaseWork(),
        onError: (Object _) {
          releaseWork();
        },
      ),
    );
    final settled = job.settle(work);
    final result = settled
        .whenComplete(() {
          authorization._unwatch();
          if (identical(_cardGeneration, job)) {
            _cardGeneration = null;
            _notify();
          }
        })
        .then((text) {
          // 清理时通知的同步监听器也可能切换会话或撤销来源。
          if (job.isCancelled || !authorization._isCurrent) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          return text;
        });
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    _notify();
    return ChatCardGenerationOperation._(result, authorization.revoke);
  }

  bool _cancelCardGeneration() {
    final job = _cardGeneration;
    if (job == null) return false;
    _cardGeneration = null;
    job.cancel();
    return true;
  }

  /// 读取当前会话的模型目标与配置快照；公开元数据由插件资源映射过滤。
  Future<ModelConfiguration> loadNativePluginModelConfiguration() async {
    final value = await _modelSelection.loadConfiguration();
    final session = currentSession;
    if (session == null) return value;
    return value.select(_modelSelection.effectiveTarget(value, session));
  }

  /// Chooses who the user is in this conversation; null follows the default.

  Future<PersonaLibrary> savePersonaLibrary(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  }) async {
    final repository = _personas.repository;
    if (repository == null) throw StateError('unavailable');
    final saved = await repository.saveGuarded(library, isCurrent: isCurrent);
    _personas.library = saved;
    _personas.failed = false;
    _personas.apply(sessions);
    _notify();
    return saved;
  }

  /// 以会话 CAS 保存人设引用，成功后才发布当前会话的内存状态。
  Future<bool> saveSessionPersonaGuarded(
    String? personaId, {
    required bool Function() isCurrent,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null || token == null || !isCurrent()) return false;
    final expectedRevision = session.revision;
    bool ownsRevision() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(token.sessionId), session) &&
        session.revision == expectedRevision;
    bool current() =>
        !_disposeStarted &&
        isCurrent() &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        ownsRevision();
    final candidate = ChatSession.fromSnapshot(session.snapshot())
      ..personaId = personaId
      ..changed(DateTime.now().toUtc());
    final saved = await _trackWrite(
      _persistence.saveGuarded(
        session,
        candidate.snapshot(),
        expectedRevision: expectedRevision,
        isCurrent: current,
      ),
    );
    final active = _canAcknowledgeWrite(current);
    if (saved && ownsRevision()) {
      session.personaId = personaId;
      session.revision = candidate.revision;
      session.updatedAt = candidate.updatedAt;
      session.savedRevision = candidate.revision;
      session.saveFailed = false;
      _personas.apply([session]);
      _notify();
    }
    return saved && active;
  }

  /// Picks up personas edited elsewhere, such as in the workshop.
  Future<void> refreshPersonas() async {
    final epoch = _selectionEpoch;
    final libraryChanged = await _personas.refreshIfChanged();
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    if (epoch != _selectionEpoch) {
      return;
    }
    final appliedChanged = _personas.apply(sessions);
    if (libraryChanged || appliedChanged) {
      _notify();
    }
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
  final _draftChanges = _ChatDraftChanges();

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
    return _dismissedRetryTurnBySession[id] != turn.id;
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
    if (turn != null && _dismissedRetryTurnBySession[session.id] != turn.id) {
      _dismissedRetryTurnBySession[session.id] = turn.id;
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

  static const _streamingNotifyInterval = Duration(milliseconds: 50);
  Timer? _streamingNotifyTimer;
  bool _streamingNotifyPending = false;

  void _cancelStreamingNotify() {
    _streamingNotifyTimer?.cancel();
    _streamingNotifyTimer = null;
    _streamingNotifyPending = false;
  }

  /// 流式增量按固定帧间隔合并刷新，避免每个 token 触发全量变量同步与摘要调度造成掉帧。
  void _scheduleStreamingNotify() {
    if (_disposed) return;
    if (_streamingNotifyTimer != null) {
      _streamingNotifyPending = true;
      return;
    }
    notifyListeners();
    _streamingNotifyTimer = Timer(_streamingNotifyInterval, () {
      _streamingNotifyTimer = null;
      if (_disposed) return;
      if (_streamingNotifyPending) {
        _streamingNotifyPending = false;
        _scheduleStreamingNotify();
      }
    });
  }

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
          : _tables?.watchChanges(session.id).listen((_) {
              if (_disposed || sessionId != session.id) return;
              _previewEpoch++;
              _notify();
            });
    }
    // 会话或群聊发言者变化后角色变量属于另一位成员，先清空再按新成员读取。
    if (_variables.sync(session)) unawaited(refreshActiveVariables());
    for (final source in _tableExtractionSources.toList()) {
      source.refresh();
    }
    _draftChanges.publish(draft);
    if (!draftOnly) notifyListeners();
    autoSummary.schedule();
    compaction.schedule();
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
  final _deferredPresentationStreams = <String, ChatMessageStream>{};
  final _sandboxProjectionHeldSessions = <String>{};

  ChatMessageStream? deferredPresentationStream(String? sessionId) =>
      sessionId == null ? null : _deferredPresentationStreams[sessionId];

  bool isSandboxProjectionHeld(String? sessionId) =>
      sessionId != null && _sandboxProjectionHeldSessions.contains(sessionId);

  void _recordDeferredPluginPresentation(
    String sessionId,
    ChatMessageStream before,
    PluginConversationPlan plan,
  ) {
    if (plan.suppressesUiRefresh) {
      _deferredPresentationStreams.putIfAbsent(sessionId, () => before);
      _sandboxProjectionHeldSessions.add(sessionId);
      return;
    }
    if (plan.isMessageChange) {
      _clearDeferredPresentation(sessionId);
    }
  }

  void _clearDeferredPresentation(String? sessionId) {
    if (sessionId == null) return;
    _deferredPresentationStreams.remove(sessionId);
    _sandboxProjectionHeldSessions.remove(sessionId);
  }


  bool send(String text) {
    if (!canSend || (text.trim().isEmpty && draftImages.isEmpty)) return false;
    final session = currentSession!;
    final retry = retryableTurn;
    if (retry != null &&
        draftImages.isEmpty &&
        session.restoredTurnId == retry.id &&
        text.trim() == retry.userText.trim()) {
      return retryLast();
    }
    return _generation._start(session, text.trim(), null, images: draftImages);
  }

  /// Atomically starts a card-owned user turn with one generation attempt.
  /// There is no observable idle gap in which a separate `/trigger` can race.
  bool sendCardMessageAndGenerate(
    String text, {
    required bool Function() isAuthorized,
  }) {
    if (!canSend || text.trim().isEmpty || !isAuthorized()) return false;
    return send(text);
  }

  /// 回应卡片已保存的用户楼层；与重试、续写和输入框草稿无关。
  bool triggerCardReply(int expectedRevision) {
    if (!canSend) return false;
    final session = currentSession!;
    if (session.revision != expectedRevision) return false;
    final stream = session.messageStream;
    if (stream.messages.length >= ChatMessageStream.maxMessages ||
        stream.turnLinks.length >= ChatMessageStream.maxTurns) {
      return false;
    }
    final lastTurn = stream.turnLinks.lastOrNull;
    final lastAssistant = lastTurn == null
        ? -1
        : stream.indexOfId(lastTurn.assistantMessageId);
    for (
      var index = stream.messages.length - 1;
      index > lastAssistant;
      index--
    ) {
      final user = stream.messages[index];
      if (user.hidden || user.mes.trim().isEmpty) continue;
      if (user.role == ChatMessageRole.user) {
        return _generation._start(session, user.mes, null, existingUser: user);
      }
      break;
    }
    if (!stream.messages.any(
      (row) => !row.hidden && row.mes.trim().isNotEmpty,
    )) {
      return false;
    }
    return _generation._start(session, '', null, assistantOnly: true);
  }

  bool sendWithCurrentResources() {
    if (!canSend) return false;
    final typed = draft.trim();
    final hasDraft = typed.isNotEmpty || draftImages.isNotEmpty;
    final text = hasDraft ? typed : retryableTurn?.userText;
    if (text == null) return false;
    // 复用已保存用户消息时附件随记录历史发送；新草稿才带上待发图片。
    return _generation._start(
      currentSession!,
      text,
      null,
      images: hasDraft ? draftImages : const [],
    );
  }

  bool retryLast() {
    final turn = retryableTurn;
    if (!canSend || turn == null) {
      return false;
    }
    return _generation._start(
      currentSession!,
      turn.userText,
      turn,
      mode: ChatGenerationMode.retry,
    );
  }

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

  bool regenerateLast({String? guidance}) {
    if (!canRegenerate) {
      return false;
    }
    final turn = currentSession!.turns.last;
    return _generation._start(
      currentSession!,
      turn.userText,
      turn,
      mode: ChatGenerationMode.regenerate,
      guidance: guidance,
    );
  }

  bool continueLast() {
    if (!canContinueLast) return false;
    final session = currentSession!;
    final turn = session.turns.last;
    return _generation._start(
      session,
      turn.userText,
      turn,
      mode: ChatGenerationMode.continueReply,
    );
  }

  bool impersonate() {
    if (!canImpersonate) return false;
    return _generation._start(
      currentSession!,
      _impersonationPrompt(currentSession!),
      null,
      mode: ChatGenerationMode.impersonate,
    );
  }

  String _impersonationPrompt(ChatSession session) {
    final persona =
        session.persona ?? _personas.library.resolve(session.personaId);
    final rawName = persona?.name.trim() ?? '';
    final name = rawName.isNotEmpty ? rawName : 'the user';
    final rawDescription = persona?.description.trim() ?? '';
    final description = rawDescription.isEmpty
        ? ''
        : rawDescription
              .replaceAll('{{user}}', name)
              .replaceAll('{{char}}', session.displayCharacterName);
    return [
      'Write the next in-character response as the user ($name), matching the narrative perspective of the conversation.',
      if (description.isNotEmpty) 'User persona: $description',
      'Return only the user\'s dialogue or action; do not speak as the character.',
    ].join('\n');
  }

  bool _current(ChatGenerationAttempt attempt) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      identical(_attempts[attempt.session.id], attempt) &&
      !_persistence.isDeleting(attempt.session.id) &&
      identical(_catalog.find(attempt.session.id), attempt.session);

  Future<bool> _saveStable(ChatSession session) async {
    final epoch = _selectionEpoch;
    final acceptance = _acceptanceSaves[session.id];
    if (acceptance != null && !await acceptance) {
      return false;
    }
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        epoch != _selectionEpoch) {
      return false;
    }
    final grantSave = _pluginGrantSaves[session.id];
    if (grantSave != null && !await grantSave) {
      return false;
    }
    // A freeze/resume cycle must also invalidate this continuation.
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        epoch != _selectionEpoch) {
      return false;
    }
    return _trackWrite(_persistence.save(session));
  }

  void _changed(ChatSession session, {bool immediate = false}) {
    session.changed(DateTime.now().toUtc());
    if (_writesFrozen || _retiredAfterRestore) {
      return;
    }
    if (_acceptanceSaves.containsKey(session.id) ||
        _pluginGrantSaves.containsKey(session.id)) {
      // Do not enqueue a tentative/stopped snapshot behind the acceptance save.
      return;
    }
    if (immediate) {
      unawaited(_trackWrite(_persistence.save(session)));
    } else {
      _persistence.checkpoint(session);
    }
  }

  Future<T> _trackWrite<T>(Future<T> operation, {bool reportFailure = true}) {
    late final Future<void> completion;
    completion = operation
        .then<void>(
          (result) {
            if (reportFailure && _writesFrozen && result == false) {
              _drainWriteFailed = true;
            }
          },
          onError: (Object _, StackTrace _) {
            if (_writesFrozen) {
              _drainWriteFailed = true;
            }
          },
        )
        .whenComplete(() => _inFlightWrites.remove(completion));
    _inFlightWrites.add(completion);
    return operation;
  }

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
    _notify();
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
    _deferredPresentationStreams.clear();
    _sandboxProjectionHeldSessions.clear();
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
    _nativeRuleNotices.dispose();
    super.dispose();
  }
}
