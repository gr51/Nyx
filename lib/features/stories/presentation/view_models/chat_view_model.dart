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
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/stories/domain/services/chat_token_counter.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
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
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';

import '../../domain/services/chat_resource_compiler.dart';
import '../../domain/services/chat_rule_evaluation.dart';
import '../../domain/services/chat_turn_planner.dart';

import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_launch_request.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/domain/services/chat_memory_note.dart';
import 'package:nyx/features/memory/domain/services/chat_memory_recall.dart';
import 'package:nyx/features/memory/domain/services/memory_recall_injector.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

import '../../application/chat_auxiliary_generation.dart';
import '../../application/chat_plugin_generation_operation.dart';
import '../../domain/models/chat_appearance_overrides.dart';
import '../../domain/models/chat_auxiliary_generation_input.dart';
import '../../domain/models/chat_character_overrides.dart';
import '../../domain/models/chat_candidate_identity.dart';

import '../../domain/models/chat_group.dart';
import '../../domain/services/chat_group_speaker_selector.dart';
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
import '../../domain/variables/chat_prompt_variables.dart';
import '../../domain/variables/global_variable_repository.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_document_owner.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';
import '../../domain/variables/variable_write_port.dart';
import '../../data/services/variable_write_adapter.dart';
import 'chat_prompt_preview_request.dart';
import 'chat_shared_variable_reader.dart';
import 'chat_variable_view.dart';
import 'chat_request_assembly.dart';
import '../../domain/models/chat_worldbook_settings.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/services/chat_card_structural_plan.dart';
import '../../domain/services/chat_message_editor.dart';
import '../../domain/services/chat_message_stream_record_replacement.dart';
import 'chat_branch_controller.dart';
import '../../domain/services/chat_request_byte_estimator.dart';
import '../../domain/services/chat_session_read_source.dart';
import '../../domain/services/chat_batch_visibility.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import 'chat_generation_attempt.dart';
import 'chat_generation_runner.dart';
import 'chat_message_edit.dart';
import 'chat_message_target.dart';
import 'chat_persona_binding.dart';
import 'chat_session_catalog.dart';
import 'chat_session_persistence.dart';
import 'chat_session_settings_token.dart';
import '../services/chat_opening_preparation.dart';
import '../services/chat_table_extraction_source.dart';
import '../services/chat_auto_summary_scheduler.dart';

part 'chat_card_generation_authorization.dart';
part 'chat_plugin_generation_policy.dart';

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
    Future<bool> Function(ChatSession, RulePack)? authorizeNativeCardRules,
    GlobalVariableRepository? globalVariables,
    this._nativePluginPrompts,
    this._nativePluginInjections,
    this._consumeNativePluginEphemeral,
    this._nativePluginVariables,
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
       _authorizeNativeCardRules = authorizeNativeCardRules,
       _planner = ChatTurnPlanner(regexMatcher),
       _personas = ChatPersonaBinding(personas) {
    final Object? characters = _characters;
    _variableReader = ChatSharedVariableReader(
      global: globalVariables,
      characters: characters is CharacterVariableRepository ? characters : null,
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
    ready = loadSessions();
  }

  final ModelConnectionRepository _connections;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final CharacterRepository? _characters;
  final ResourceCatalogRepository? resources;
  final ChatGenerationRunner _runner;
  final int _defaultMaxTokens;
  final int? _maxRequestBytes;
  final ChatTurnPlanner _planner;
  final RegexMatcher? _regexMatcher;
  final ChatPersonaBinding _personas;
  final MemoryRepository? _memory;
  final Map<String, List<ChatImageAttachment>> _imageDrafts = {};

  List<ChatImageAttachment> get draftImages =>
      List.unmodifiable(_imageDrafts[sessionId] ?? const []);

  bool addDraftImage(
    ChatImageAttachment image, {
    required String expectedSessionId,
  }) {
    if (!canSend ||
        sessionId != expectedSessionId ||
        !image.isValid ||
        draftImages.length >= ChatImageAttachment.maxPerMessage)
      return false;
    _imageDrafts[expectedSessionId] = [...draftImages, image];
    _previewEpoch++;
    _notify();
    return true;
  }

  void removeDraftImage(int index) {
    if (!canSend || index < 0 || index >= draftImages.length) return;
    _imageDrafts[sessionId!] = [...draftImages]..removeAt(index);
    _previewEpoch++;
    _notify();
  }

  final MemoryVectorIndexer? _memoryVectors;
  final List<String> Function()? _nativePluginPrompts;
  final List<NyxPromptInjection> Function()? _nativePluginInjections;
  final void Function(List<NyxPromptInjection> used)?
  _consumeNativePluginEphemeral;
  final _nativePromptSnapshots = Expando<List<NyxPromptInjection>>();
  final _nativeRawOperations = <void Function()>{};
  final Map<String, Object?> Function()? _nativePluginVariables;
  final TableRepository? _tables;
  final RuleRepository? _rules;
  final Future<RulePack?> Function(ChatSession)? _nativeCardRules;
  final Future<bool> Function(ChatSession, RulePack)? _authorizeNativeCardRules;
  final Set<ChatTableExtractionSource> _tableExtractionSources = {};
  StreamSubscription<TableChangeEvent>? _tableChanges;
  String? _tableSessionId;
  late final ChatSharedVariableReader _variableReader;
  ChatSession? _variableSession;
  ChatSharedVariables _sharedVariables = (global: null, character: null);

  /// [_sharedVariables] 中角色表所属的成员；群聊发言者变化时重新读取。
  String? _sharedCharacterId;
  int _variableRead = 0;
  late final ChatSessionCatalog _catalog;
  late final ChatSessionPersistence _persistence;
  late final Future<void> ready;
  ChatGenerationAttempt? _attempt;
  static const _impersonationPreviewInterval = Duration(milliseconds: 33);
  Timer? _impersonationPreviewTimer;
  ChatAuxiliaryGeneration? _pluginGeneration;
  late final _pluginGenerationPolicy = _ChatPluginGenerationPolicyOwner(this);
  Future<String>? _pluginGenerationWork;
  ChatAuxiliaryGeneration? _cardGeneration;
  Future<String>? _cardGenerationWork;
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
      readVariables: () => _variableView(session).snapshot(),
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

  ChatGroupSpeakerSelector? _groupSpeakerSelector;

  /// 无群聊时以当前会话角色为首位建立成员快照，不重建已有消息流。
  Future<bool> setGroup(
    ChatSessionSettingsToken token,
    ChatGroup? value, {
    required ChatGroup? expected,
  }) async {
    if (!isSettingsCurrent(token) || !canChangeModel) return false;
    final session = currentSession!;
    if (session.group != expected) return false;
    _savingSessionSettings = true;
    try {
      session.group = value;
      session.pendingGroupSpeaker = null;
      _changed(session);
      final saved = _trackWrite(_persistence.save(session));
      _notify();
      return await saved && isSettingsCurrent(token);
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  Future<bool> selectGroupSpeaker(String id) {
    final token = captureSettings();
    final group = currentSession?.group;
    final member = group?.member(id);
    if (token == null || group == null || member?.canSpeak != true) {
      return Future.value(false);
    }
    return setGroup(token, group.withManualSpeaker(id), expected: group);
  }

  Future<bool> setSessionNote(
    ChatSessionSettingsToken token,
    ChatSessionNote value, {
    ChatSessionNote? expected,
  }) async {
    if (!isSettingsCurrent(token) || !canChangeModel || !value.valid) {
      return false;
    }
    final session = currentSession!;
    if (expected != null && session.sessionNote != expected) return false;
    _savingSessionSettings = true;
    try {
      if (session.sessionNote != value) {
        session.sessionNote = value;
        _changed(session);
      }
      final saved = _trackWrite(_persistence.save(session));
      _notify();
      return await saved && isSettingsCurrent(token);
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  Future<bool> setCharacterOverrides(
    ChatSessionSettingsToken token,
    ChatCharacterOverrides value, {
    required ChatCharacterOverrides expected,
  }) async {
    if (!isSettingsCurrent(token) || !canChangeModel || !value.isValid) {
      return false;
    }
    final session = currentSession!;
    if (session.characterOverrides != expected) return false;
    _savingSessionSettings = true;
    try {
      if (session.characterOverrides != value) {
        session.characterOverrides = value;
        _changed(session);
      }
      final saved = _trackWrite(_persistence.save(session));
      _notify();
      return await saved && isSettingsCurrent(token);
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  Future<bool> setSamplingOverrides(
    ChatSessionSettingsToken token,
    ChatSamplingOverrides value, {
    required ChatSamplingOverrides expected,
  }) async {
    if (!isSettingsCurrent(token) || !canChangeModel || !value.valid) {
      return false;
    }
    final session = currentSession!;
    if (session.samplingOverrides != expected) return false;
    _savingSessionSettings = true;
    try {
      if (session.samplingOverrides != value) {
        session.samplingOverrides = value;
        _changed(session);
      }
      final saved = _trackWrite(_persistence.save(session));
      _notify();
      return await saved && isSettingsCurrent(token);
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  SamplingParameters _resolveSampling(SamplingParameters? preset) =>
      SamplingParameters(
        temperature: preset?.temperature,
        topP: preset?.topP,
        frequencyPenalty: preset?.frequencyPenalty,
        presencePenalty: preset?.presencePenalty,
        maxTokens: preset?.omitMaxTokens == true
            ? null
            : preset?.maxTokens ?? _defaultMaxTokens,
        omitMaxTokens: preset?.omitMaxTokens == true,
      );

  bool get canChangeResources => canChangeModel;

  bool setWorldbookSettings(
    ChatSessionSettingsToken token,
    ChatWorldbookSettings value,
  ) {
    if (!isSettingsCurrent(token) || !canChangeResources) return false;
    final session = currentSession!;
    if (session.worldbookSettings == value) return true;
    session.worldbookSettings = value;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool canManageSession(String id) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      _catalog.ready &&
      _catalog.find(id) != null &&
      !_persistence.isDeleting(id) &&
      !_editingMessage &&
      !_savingSessionSettings &&
      _attempt?.session.id != id &&
      !_acceptanceSaves.containsKey(id) &&
      !_pluginGrantSaves.containsKey(id);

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
    }
    return _trackWrite(_persistence.save(session));
  }

  Future<bool> deleteSession(String id) async {
    if (!canDeleteSession(id)) return false;
    _selectionEpoch++;
    final session = _catalog.find(id)!;
    if (identical(currentSession, session)) _settingsEpoch++;
    final operation = _trackWrite(_persistence.delete(session));
    _notify();
    final deleted = await operation;
    if (deleted) {
      if (identical(currentSession, session)) _settingsEpoch++;
      _catalog.remove(session);
      _persistence.finishDeletion(id);
    }
    _notify();
    return deleted;
  }

  bool get canEditMessages => canChangeModel;

  ChatMessageRecord? _messageRecordFor(
    ChatSession session,
    ChatMessagePart part,
    ChatTurn? turn,
  ) {
    final stream = session.messageStream;
    if (part == ChatMessagePart.opening) return stream.opening;
    final link = stream.turnLinks
        .where((link) => link.state.id == turn?.id)
        .firstOrNull;
    if (link == null) return null;
    final id = part == ChatMessagePart.user
        ? link.userMessageId
        : link.assistantMessageId;
    return id == null ? null : stream.messageAt(stream.indexOfId(id));
  }

  ChatMessageTarget? captureMessage(ChatMessagePart part, [String? turnId]) {
    final token = captureSettings();
    if (token == null || !canChangeModel) return null;
    final session = currentSession!;
    ChatTurn? selected;
    if (part != ChatMessagePart.opening) {
      for (final turn in session.turns) {
        if (turn.id == turnId) selected = turn;
      }
      if (selected == null || selected.status == ChatTurnStatus.generating) {
        return null;
      }
    }
    final visibility = switch (part) {
      ChatMessagePart.opening => session.openingVisibility,
      ChatMessagePart.user => selected!.userVisibility,
      ChatMessagePart.assistant => selected!.assistantVisibility,
    };
    final original = switch (part) {
      ChatMessagePart.opening => session.opening,
      ChatMessagePart.user => selected!.userText,
      ChatMessagePart.assistant => selected!.assistantText,
    };
    if (visibility == ChatMessageVisibility.deleted ||
        (part == ChatMessagePart.opening && original.isEmpty)) {
      return null;
    }
    final record = _messageRecordFor(session, part, selected);
    if (record == null) return null;
    return ChatMessageTarget(
      session: token,
      generation: _generationEpoch,
      part: part,
      visibility: visibility,
      original: original,
      record: record,
      turn: selected,
    );
  }

  bool isMessageCurrent(ChatMessageTarget target) {
    if (!isSettingsCurrent(target.session) ||
        !canChangeModel ||
        target.generation != _generationEpoch) {
      return false;
    }
    final current = captureMessage(target.part, target.turn?.id);
    if (current == null ||
        target.record == null ||
        !identical(current.record, target.record) ||
        current.visibility != target.visibility ||
        current.original != target.original) {
      return false;
    }
    if (target.part == ChatMessagePart.opening) {
      return current.turn == null && target.turn == null;
    }
    return current.turn != null &&
        target.turn != null &&
        current.turn!.id == target.turn!.id;
  }

  bool setMessageVisibility(
    ChatMessageTarget target,
    ChatMessageVisibility value,
  ) {
    if (!isMessageCurrent(target)) return false;
    if (target.visibility == value) return true;
    final session = currentSession!;
    if (target.part == ChatMessagePart.opening) {
      session.openingVisibility = value;
      if (value == ChatMessageVisibility.deleted) session.opening = '';
    } else {
      final turnId = target.turn!.id;
      final index = session.turns.indexWhere((t) => t.id == turnId);
      if (index < 0) return false;
      // 按捕获的稳定消息身份改写，回合身份保持不变。
      session.replaceMessageStream(
        session.messageStream.withMessageVisibility(target.record!.id, value),
      );
      if (value == ChatMessageVisibility.deleted) {
        if (session.restoredTurnId == turnId) session.restoredTurnId = null;
        if (index == session.turns.length - 1) session.failure = null;
      }
    }
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  /// Applies captured targets together with one session revision and save.
  Future<bool> applyBatchVisibility(
    List<ChatMessageTarget> targets,
    ChatMessageVisibility visibility,
  ) async {
    if (!canChangeModel || targets.isEmpty) return false;
    final session = currentSession!;
    if (targets.any(
      (target) =>
          !isSettingsCurrent(target.session) ||
          target.generation != _generationEpoch ||
          target.session.sessionId != session.id ||
          !isMessageCurrent(target),
    )) {
      return false;
    }
    final result = applyChatBatchVisibility(
      session: session,
      targets: [
        for (final target in targets)
          ChatBatchVisibilityTarget(part: target.part, turnId: target.turn?.id),
      ],
      visibility: visibility,
    );
    session.openingVisibility = result.openingVisibility;
    session.opening = result.opening;
    // 只把批处理确实改动的消息按 messageId 写回消息流。
    final stream = session.messageStream;
    var next = stream;
    for (final link in stream.turnLinks) {
      final turn = result.turns.firstWhere((item) => item.id == link.state.id);
      final userId = link.userMessageId;
      if (userId != null && turn.userVisibility != link.state.userVisibility) {
        next = next.withMessageVisibility(userId, turn.userVisibility);
      }
      if (turn.assistantVisibility != link.state.assistantVisibility) {
        next = next.withMessageVisibility(
          link.assistantMessageId,
          turn.assistantVisibility,
        );
      }
    }
    if (!identical(next, stream)) session.replaceMessageStream(next);
    if (visibility == ChatMessageVisibility.deleted) {
      if (targets.any((target) => target.turn?.id == session.restoredTurnId)) {
        session.restoredTurnId = null;
      }
      if (session.turns.isNotEmpty &&
          session.turns.last.status != ChatTurnStatus.generating) {
        session.failure = session.turns.last.failure;
      }
    }
    _changed(session);
    final saved = _trackWrite(_persistence.save(session));
    _notify();
    return saved;
  }

  ChatMessageEdit? captureMessageEdit(ChatMessagePart part, [String? turnId]) {
    if (!canEditMessages || captureMessage(part, turnId) == null) return null;
    final session = currentSession!;
    ChatTurn? selected;
    if (part != ChatMessagePart.opening) {
      for (final turn in session.turns) {
        if (turn.id == turnId) selected = turn;
      }
      if (selected == null || selected.status == ChatTurnStatus.generating) {
        return null;
      }
    }
    final text = switch (part) {
      ChatMessagePart.opening => session.opening,
      ChatMessagePart.user => selected!.userText,
      ChatMessagePart.assistant => selected!.assistantText,
    };
    if (text.trim().isEmpty) return null;
    final record = _messageRecordFor(session, part, selected);
    if (record == null) return null;
    return ChatMessageEdit(
      settings: captureSettings()!,
      generation: _generationEpoch,
      part: part,
      original: text,
      record: record,
      turn: selected,
    );
  }

  bool _editIsCurrent(ChatMessageEdit edit) {
    if (!isSettingsCurrent(edit.settings) ||
        edit.generation != _generationEpoch ||
        busy) {
      return false;
    }
    final session = currentSession!;
    if (edit.record == null ||
        !identical(
          _messageRecordFor(session, edit.part, edit.turn),
          edit.record,
        )) {
      return false;
    }
    if (edit.part == ChatMessagePart.opening) {
      return session.openingVisibility != ChatMessageVisibility.deleted &&
          session.opening == edit.original;
    }
    final captured = edit.turn;
    final current = session.turns
        .where((turn) => turn.id == captured?.id)
        .firstOrNull;
    if (captured == null || current == null) return false;
    // 回合只是可重建投影；目标消息记录未变时，不以投影对象引用判定过期。
    if (edit.part == ChatMessagePart.user) {
      return current.userText == edit.original &&
          current.userVisibility == captured.userVisibility &&
          current.userVisibility != ChatMessageVisibility.deleted;
    }
    return current.assistantText == edit.original &&
        current.assistantVisibility == captured.assistantVisibility &&
        current.assistantVisibility != ChatMessageVisibility.deleted &&
        current.assistantCandidateIds[current.selectedReply] ==
            captured.assistantCandidateIds[captured.selectedReply];
  }

  Future<ChatMessageEditResult> saveMessageEdit(
    ChatMessageEdit edit,
    String text,
  ) async {
    if (!canEditMessages || !_editIsCurrent(edit)) {
      return ChatMessageEditResult.stale;
    }
    if (!ChatMessageLimits.accepts(edit.part, text)) {
      return ChatMessageEditResult.invalid;
    }
    if (text == edit.original) return ChatMessageEditResult.unchanged;
    final session = currentSession!;
    final selection = session.resources;
    _editingMessage = true;
    _notify();
    try {
      final String rewritten;
      try {
        rewritten = await rewriteChatMessageEdit(
          text: text,
          part: edit.part,
          ruleIds: selection.regexRuleIds,
          resources: resources,
          matcher: _regexMatcher,
          macros: session.macros,
        );
      } catch (_) {
        return ChatMessageEditResult.regexFailed;
      }
      if (!_editIsCurrent(edit) || session.resources != selection) {
        return ChatMessageEditResult.stale;
      }
      if (!ChatMessageLimits.accepts(edit.part, rewritten)) {
        return ChatMessageEditResult.invalid;
      }
      if (rewritten == edit.original) return ChatMessageEditResult.unchanged;
      if (edit.part == ChatMessagePart.opening) {
        session.opening = rewritten;
      } else {
        final record = edit.record!;
        session.replaceMessageStream(
          session.messageStream.withMessageText(
            record.id,
            rewritten,
            candidateId: edit.part == ChatMessagePart.assistant
                ? record.candidateIds[record.swipeId]
                : null,
          ),
        );
        if (edit.part == ChatMessagePart.user &&
            session.restoredTurnId == edit.turn!.id) {
          session.restoredTurnId = null;
        }
      }
      session.changed(DateTime.now().toUtc());
      final saved = await _trackWrite(_persistence.save(session));
      return saved
          ? ChatMessageEditResult.saved
          : ChatMessageEditResult.saveFailed;
    } finally {
      _editingMessage = false;
      _notify();
    }
  }

  bool get canChangeOpening =>
      canChangeModel &&
      currentSession!.messageStream.turnLinks.isEmpty &&
      currentSession!.openingVisibility != ChatMessageVisibility.deleted &&
      currentSession!.openingChoices.length > 1;

  bool selectOpening(ChatSessionSettingsToken token, int index) {
    if (!isSettingsCurrent(token) || !canChangeOpening) return false;
    final session = currentSession!;
    final previous = session.opening;
    final previousIndex = session.openingIndex;
    if (!session.selectOpening(index)) return false;
    if (session.opening == previous && session.openingIndex == previousIndex) {
      return true;
    }
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool setResources(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) {
    if (!isSettingsCurrent(token) || !canChangeResources) return false;
    final session = currentSession!;
    if (session.resources == value) return true;
    session.resources = value;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  Future<Map<String, Object?>> readVariableScope(NyxVariableScope scope) async {
    final session = currentSession;
    if (session == null) throw StateError('当前没有聊天会话');
    final VariableSnapshot snapshot;
    final VariableAddress address;
    switch (scope) {
      case NyxVariableScope.global:
        final global = _variableReader.global;
        if (global == null) throw StateError('当前聊天未提供全局变量持久化仓库');
        snapshot = await global.load();
        address = VariableAddress.global();
      case NyxVariableScope.character:
        final characters = _variableReader.characters;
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
    final global = _variableReader.global;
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
        final repository = _variableReader.characters;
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

  /// Card scripts never mutate the live session before durable publication.
  /// The renderer lease is checked again at the repository's rename admission
  /// boundary; an OS rename already in flight cannot be cancelled by revocation.
  ///
  /// [scopedVariables] is the complete script-owned table (`preset`, `script:*`
  /// and `extension:*` entries). It is persisted inside the same opaque chat
  /// metadata map as `variables`, under `scriptVariables`, and is only written
  /// when the caller actually owns that table.
  ///
  /// [metadataPatch] is the narrow metadata channel used by card scripts. It
  /// accepts only `scriptButtons`, holding the complete button table
  /// `{scriptId: [{name, visible}]}`; an empty table clears every button.
  /// Other chat metadata is preserved and unknown keys are rejected before
  /// publication, so a card script cannot rewrite host-owned metadata.
  Future<int> commitCardScriptStream(
    ChatMessageStream stream, {
    List<ChatMessageRecord> updates = const [],
    Map<String, Object?> scopedVariables = const {},
    Map<String, Object?> metadataPatch = const {},
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    final patch = _cardScriptMetadataPatch(metadataPatch);
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        !canEditMessages ||
        _memorySummary != null ||
        !isCurrent() ||
        session.revision != expectedRevision) {
      throw StateError('stale');
    }
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    final original = session.messageStream;
    if (stream.messages.length != original.messages.length ||
        stream.openingMessageId != original.openingMessageId) {
      throw StateError('unavailable');
    }
    // Rebuild only affected projection links through the existing owner helper.
    // Never trust script-provided turn state, MVU authorization or grants.
    var next = original;
    for (final record in updates) {
      final previous = original.messageAt(original.indexOfId(record.id));
      if (previous == null || record.role != previous.role) {
        throw StateError('invalid');
      }
      if (record.hidden == previous.hidden &&
          record.swipeId == previous.swipeId &&
          listEquals(record.swipes, previous.swipes)) {
        next = next.copyWith(
          messages: [
            for (final item in next.messages)
              item.id == record.id ? record : item,
          ],
        );
      } else {
        next = replaceChatMessageStreamRecord(next, record);
      }
    }
    next = next.copyWith(
      chatMetadata: {
        ...original.chatMetadata,
        'variables': VariableValues(stream.chatVariables).entries,
        if (scopedVariables.isNotEmpty) 'scriptVariables': scopedVariables,
        ...patch,
      },
    );
    return _publishCardScriptStream(
      session,
      token,
      next,
      restoredTurnId: session.restoredTurnId,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
    );
  }

  static const _cardScriptMetadataKeys = {'scriptButtons'};
  static final _cardScriptButtonId = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$',
  );

  /// 只接受 `scriptButtons` 的白名单补丁，并在发布前做防御性深拷贝。
  /// 键、按钮名、可见性以及数量在这里复核，宿主之外的调用方无法借此写入其他元数据。
  static Map<String, Object?> _cardScriptMetadataPatch(
    Map<String, Object?> patch,
  ) {
    if (patch.isEmpty) return const {};
    if (patch.keys.any((key) => !_cardScriptMetadataKeys.contains(key))) {
      throw StateError('invalid');
    }
    final table = patch['scriptButtons'];
    if (table is! Map || table.length > 32) throw StateError('invalid');
    final buttonsByScript = <String, Object?>{};
    for (final entry in table.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (scriptId is! String ||
          !_cardScriptButtonId.hasMatch(scriptId) ||
          buttons is! List ||
          buttons.length > 64) {
        throw StateError('invalid');
      }
      final copied = <Object?>[];
      for (final button in buttons) {
        if (button is! Map) throw StateError('invalid');
        final name = button['name'];
        final visible = button.containsKey('visible')
            ? button['visible']
            : true;
        if (name is! String ||
            name.isEmpty ||
            name.length > 128 ||
            visible is! bool) {
          throw StateError('invalid');
        }
        copied.add(
          Map<String, Object?>.unmodifiable({'name': name, 'visible': visible}),
        );
      }
      buttonsByScript[scriptId] = List<Object?>.unmodifiable(copied);
    }
    return Map<String, Object?>.unmodifiable({
      'scriptButtons': Map<String, Object?>.unmodifiable(buttonsByScript),
    });
  }

  /// Commit only membership and order from a frozen plan. The live owner
  /// supplies surviving records, projection links and session metadata.
  /// New unlinked records are canonical, but the legacy turn UI omits them.
  Future<int> commitCardScriptStructure(
    ChatMessageStream stream, {
    required String sessionId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        session.id != sessionId ||
        !canEditMessages ||
        _memorySummary != null ||
        session.revision != expectedRevision ||
        !isCurrent()) {
      throw StateError('stale');
    }
    if (_catalog.repository is! ChatSessionGuardedWrite) {
      throw StateError('unavailable');
    }
    bool matchesSource(ChatMessageStream live) {
      final source = live.messageAt(sourceIndex);
      return source?.id == sourceId && source?.swipeId == sourceSwipeId;
    }

    final before = session.messageStream;
    if (!matchesSource(before)) throw StateError('stale');
    final next = const ChatCardStructuralPlan().rebuild(
      before: before,
      messages: stream.messages,
    );
    if (identical(next, before)) return expectedRevision;

    final last = next.turnLinks.lastOrNull?.state.id;
    final timing = session.worldbookTiming;
    if (timing != null &&
        (timing.turnId != last ||
            next.messages.length < before.messages.length ||
            before.messages.indexed.any(
              (item) => item.$2.id != next.messages[item.$1].id,
            ) ||
            !listEquals(
              before.turnLinks.map((link) => link.state.id).toList(),
              next.turnLinks.map((link) => link.state.id).toList(),
            ))) {
      // 尾部追加不会挪动已有楼层的计时位置；插入、删除或重排旧楼层则会。
      throw StateError('unavailable');
    }
    var restored = session.restoredTurnId;
    if (restored != null && restored != last) {
      if (next.turnLinks.any((link) => link.state.id == restored)) {
        // A restored draft remains associated with its retryable tail.
        throw StateError('unavailable');
      }
      restored = null; // Its pair was removed. Keep the text in the composer.
    }
    return _publishCardScriptStream(
      session,
      token,
      next,
      restoredTurnId: restored,
      expectedRevision: expectedRevision,
      // Check the old frame through write admission. A successful structural
      // commit may itself move or delete that frame's source record.
      isCurrent: () => isCurrent() && matchesSource(session.messageStream),
    );
  }

  Future<int> _publishCardScriptStream(
    ChatSession session,
    ChatSessionSettingsToken token,
    ChatMessageStream next, {
    required String? restoredTurnId,
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    final candidate = ChatSession.fromSnapshot(session.snapshot());
    candidate.replaceMessageStream(next);
    candidate.restoredTurnId = restoredTurnId;
    candidate.changed(DateTime.now().toUtc());
    final snapshot = candidate.snapshot();
    bool ownsRevision() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(token.sessionId), session) &&
        session.revision == expectedRevision;
    bool current() =>
        !_disposeStarted &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        !busy &&
        _memorySummary == null &&
        ownsRevision() &&
        isCurrent();
    _editingMessage = true;
    _committingCardScript = true;
    try {
      final saved = await _trackWrite(
        _persistence.saveGuarded(
          session,
          snapshot,
          expectedRevision: expectedRevision,
          isCurrent: current,
        ),
      );
      final active = current();
      // 重命名发出后可能正好切换会话或卸载卡片。磁盘已提交时同步原会话，
      // 但不向失效的卡片回传成功，也不替换新会话或恢复后的对象。
      if (saved && ownsRevision()) {
        session.replaceMessageStream(next);
        session.restoredTurnId = restoredTurnId;
        session.revision = snapshot.revision;
        session.updatedAt = snapshot.updatedAt;
        session.savedRevision = snapshot.revision;
        session.saveFailed = false;
        if (identical(currentSession, session)) _previewEpoch++;
      }
      if (!active) throw StateError('stale');
      if (!saved) throw StateError('save_failed');
      return snapshot.revision;
    } finally {
      _committingCardScript = false;
      _editingMessage = false;
      _notify();
    }
  }

  Future<void> _saveNativeStream(
    String sessionId,
    ChatMessageStream stream, {
    bool clearRestoredTurn = false,
    bool Function()? isCurrent,
  }) async {
    final token = captureSettings();
    if (token == null ||
        token.sessionId != sessionId ||
        !canManageSession(sessionId) ||
        _catalog.repository is! ChatSessionGuardedWrite ||
        isCurrent?.call() == false) {
      throw StateError('当前会话暂时无法编辑消息');
    }
    final session = currentSession!;
    final expectedRevision = session.revision;
    final restoredTurnId = clearRestoredTurn ? null : session.restoredTurnId;
    final candidate = ChatSession.fromSnapshot(session.snapshot())
      ..replaceMessageStream(stream)
      ..restoredTurnId = restoredTurnId
      ..changed(DateTime.now().toUtc());
    final snapshot = candidate.snapshot();
    bool ownsSession() =>
        !_retiredAfterRestore && identical(_catalog.find(sessionId), session);
    bool current() =>
        !_disposeStarted &&
        isSettingsCurrent(token) &&
        ownsSession() &&
        identical(currentSession, session) &&
        session.revision == expectedRevision &&
        isCurrent?.call() != false;

    _nativeMessageWriteSession = session;
    _editingMessage = true;
    Future<bool> publish() async {
      try {
        final saved = await _persistence.saveGuarded(
          session,
          snapshot,
          expectedRevision: expectedRevision,
          isCurrent: current,
        );
        final active = current();
        // 已受理的系统重命名不能撤销。只同步原目录中的旧会话对象，
        // 不能把写入结果发布到新会话，也不能给失效租约返回成功。
        if (saved && ownsSession() && session.revision == expectedRevision) {
          session.replaceMessageStream(stream);
          session.restoredTurnId = restoredTurnId;
          session.revision = snapshot.revision;
          session.updatedAt = snapshot.updatedAt;
          session.savedRevision = snapshot.revision;
          session.saveFailed = false;
          _previewEpoch++;
        }
        return saved && active;
      } finally {
        final pendingDraft = _pendingNativeMessageDraft;
        _nativeMessageWriteSession = null;
        _pendingNativeMessageDraft = null;
        _editingMessage = false;
        if (pendingDraft != null && ownsSession()) {
          session.draft = pendingDraft;
          session.draftRevision++;
          session.restoredTurnId = null;
          _changed(session, immediate: _disposed);
        }
        _notify();
      }
    }

    if (!await _trackWrite(publish(), reportFailure: false)) {
      throw StateError('无法保存会话消息');
    }
  }

  Future<NyxPluginMessage> insertNativeMessage(
    String sessionId,
    NyxPluginMessage message, {
    int? beforeIndex,
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId || !canEditMessages) {
      throw StateError('当前会话暂时无法编辑消息');
    }
    final stream = session.messageStream;
    final id = 'msg-${newOpaqueId().replaceAll(RegExp(r'[^a-z0-9-]'), '')}';
    final role = ChatMessageRole.values.byName(message.role);
    final texts = message.swipes.isEmpty ? [message.text] : message.swipes;
    RangeError.checkValidIndex(message.swipeIndex, texts, 'swipeIndex');
    final record = ChatMessageRecord(
      id: id,
      role: role,
      name: role == ChatMessageRole.assistant ? session.character.name : '',
      hidden: message.hidden,
      mes: texts[message.swipeIndex],
      createdAt: DateTime.now().toUtc(),
      swipes: texts,
      swipeId: message.swipeIndex,
    );
    final index = RangeError.checkValueInInterval(
      beforeIndex ?? stream.messages.length,
      0,
      stream.messages.length,
      'beforeIndex',
    );
    final messages = [...stream.messages]..insert(index, record);
    await _saveNativeStream(
      sessionId,
      stream.copyWith(messages: messages),
      isCurrent: isCurrent,
    );
    return NyxPluginMessage(
      id: id,
      role: role.value,
      text: record.mes,
      swipeIndex: record.swipeId,
      hidden: record.hidden,
      swipes: record.swipes,
    );
  }

  Future<NyxPluginMessage> updateNativeMessage(
    String sessionId,
    String id,
    NyxPluginMessage message, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    if (message.role != old.role.value) throw StateError('不能更改已有消息角色');
    final texts = message.swipes.isEmpty
        ? [
            for (final (index, text) in old.swipes.indexed)
              index == message.swipeIndex ? message.text : text,
          ]
        : message.swipes;
    if (message.swipeIndex < 0 || message.swipeIndex >= texts.length) {
      throw RangeError('swipeIndex');
    }
    final candidateIds = ChatCandidateIdentity.forSlotUpdate(
      old.candidateIds,
      texts.length,
      replaceAll:
          message.swipes.isNotEmpty && !listEquals(message.swipes, old.swipes),
    );
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: message.hidden,
      mes: texts[message.swipeIndex],
      createdAt: old.createdAt,
      swipes: texts,
      candidateIds: candidateIds,
      swipeId: message.swipeIndex,
      variables: [
        for (final id in candidateIds)
          old.candidateIds.contains(id)
              ? old.variables[old.candidateIds.indexOf(id)]
              : const <String, Object?>{},
      ],
      swipeInfo: [
        for (final id in candidateIds)
          old.candidateIds.contains(id)
              ? old.swipeInfo[old.candidateIds.indexOf(id)]
              : const <String, Object?>{},
      ],
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
    return NyxPluginMessage(
      id: id,
      role: updated.role.value,
      text: updated.mes,
      swipeIndex: updated.swipeId,
      hidden: updated.hidden,
      swipes: updated.swipes,
    );
  }

  Future<void> deleteNativeMessage(
    String sessionId,
    String id, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    if (stream.indexOfId(id) < 0) throw StateError('消息 ID 不属于当前会话');
    final openingId = stream.openingMessageId == id
        ? null
        : stream.openingMessageId;
    final removedLink = stream.turnLinks
        .where(
          (link) => link.userMessageId == id || link.assistantMessageId == id,
        )
        .firstOrNull;
    await _saveNativeStream(
      sessionId,
      ChatMessageStream(
        messages: stream.messages.where((item) => item.id != id).toList(),
        openingMessageId: openingId,
        openingVisibility: openingId == null
            ? ChatMessageVisibility.visible
            : stream.openingVisibility,
        turnLinks: stream.turnLinks
            .where((link) => link != removedLink)
            .toList(),
        chatMetadata: stream.chatMetadata,
        characterVariables: stream.characterVariables,
      ),
      // 消息删除和失效的重试关联必须在同一份快照提交。
      clearRestoredTurn:
          removedLink != null && session.restoredTurnId == removedLink.state.id,
      isCurrent: isCurrent,
    );
  }

  Future<void> setNativeMessageHidden(
    String sessionId,
    String id,
    bool hidden, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: hidden,
      mes: old.mes,
      createdAt: old.createdAt,
      swipes: old.swipes,
      candidateIds: old.candidateIds,
      swipeId: old.swipeId,
      variables: old.variables,
      swipeInfo: old.swipeInfo,
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
  }

  Future<void> selectNativeSwipe(
    String sessionId,
    String id,
    int index, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    final selected = old?.selectSwipe(index);
    if (old == null || selected == null) throw StateError('消息或 swipe 不属于当前会话');
    await _saveNativeStream(
      sessionId,
      stream.copyWith(
        messages: [
          for (final item in stream.messages) item.id == id ? selected : item,
        ],
      ),
      isCurrent: isCurrent,
    );
  }

  Future<void> addNativeSwipe(
    String sessionId,
    String id,
    String text, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messageAt(stream.indexOfId(id));
    if (old == null ||
        old.role != ChatMessageRole.assistant ||
        old.swipes.length >= ChatMessageRecord.maxSwipes) {
      throw StateError('无法新增此消息的 swipe');
    }
    final swipes = [...old.swipes, text];
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: text,
      createdAt: old.createdAt,
      swipes: swipes,
      candidateIds: [
        ...old.candidateIds,
        ChatCandidateIdentity.fresh(old.candidateIds),
      ],
      swipeId: swipes.length - 1,
      variables: [...old.variables, const {}],
      swipeInfo: [...old.swipeInfo, const {}],
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      replaceChatMessageStreamRecord(stream, updated),
      isCurrent: isCurrent,
    );
  }

  Future<void> replaceNativeMessageVariables(
    String sessionId,
    String messageId,
    Map<String, Object?> values, {
    bool Function()? isCurrent,
  }) async {
    final session = currentSession;
    if (session == null || session.id != sessionId) {
      throw StateError('当前会话身份已失效');
    }
    final stream = session.messageStream;
    final old = stream.messages
        .where((item) => item.id == messageId)
        .firstOrNull;
    if (old == null) throw StateError('消息 ID 不属于当前会话');
    final safe = VariableValues(values).entries;
    final variables = [...old.variables];
    variables[old.swipeId] = safe;
    final updated = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: old.mes,
      createdAt: old.createdAt,
      swipes: old.swipes,
      candidateIds: old.candidateIds,
      swipeId: old.swipeId,
      variables: variables,
      swipeInfo: old.swipeInfo,
      extra: old.extra,
    );
    await _saveNativeStream(
      sessionId,
      stream.copyWith(
        messages: [
          for (final item in stream.messages)
            item.id == messageId ? updated : item,
        ],
      ),
      isCurrent: isCurrent,
    );
  }

  ChatGenerationRepository _pluginGenerationRepository(
    PluginGenerationAuthorization authorization,
  ) => PluginScopedGenerationRepository(
    delegate: _runner.repository,
    scope: PluginModelGenerationScope.authorized(authorization),
  );

  Stream<String> streamNativeRaw(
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
    unawaited(revoked.then((_) => abort()));
    unawaited(request.cancellationToken?.whenCancelled.then((_) => abort()));
    StreamIterator<ChatGenerationEvent>? iterator;
    try {
      final configuration = await _connections.loadConfiguration();
      if (!valid() || aborted.isCompleted) return;
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(
          _decisionTarget(configuration, session!),
        ),
        cursors: session.routingCursors,
        tokenizerProvider: _tokenizerProvider,
      );
      final connection = allocation?.plan.candidates.firstOrNull?.connection;
      if (connection == null) throw StateError('当前会话未配置可用模型');
      // 生成对象在构造时读取调用链用途，同步包裹即可计入插件用量。
      final generation = runWithUsagePurpose(
        UsagePurpose.plugin,
        () => _pluginGenerationRepository(authorization).generate(
          connection: connection,
          messages: [
            if (request.systemPrompt != null)
              ChatMessage(
                role: ChatMessageRole.system,
                content: request.systemPrompt!,
              ),
            for (final message in request.messages)
              ChatMessage(
                role: ChatMessageRole.values.byName(message.role),
                content: message.text,
              ),
          ],
          sampling: SamplingParameters(maxTokens: request.maxTokens),
        ),
      );
      cancelGeneration = generation.cancel;
      iterator = StreamIterator(generation.events);
      while (true) {
        if (!valid() || aborted.isCompleted) return;
        final moved = await Future.any([iterator.moveNext(), aborted.future]);
        if (!valid() || aborted.isCompleted) return;
        if (!moved) return;
        switch (iterator.current) {
          case ChatTextDelta(:final text):
            yield text;
          case ChatCompleted():
            return;
          default:
            continue;
        }
      }
    } on ChatFailure {
      rethrow;
    } catch (_) {
      // 原始生成只返回公开失败分类，底层连接异常不得带出凭据或响应正文。
      throw const ChatFailure(ChatFailureKind.request);
    } finally {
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
      !_pluginGrantSaves.containsKey(token.sessionId) &&
      currentSession!.pluginGrants.contains(grant);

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
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) => _startPluginGeneration(
    authorization: authorization,
    token: token,
    grant: grant,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: rawMessages,
    isRendererCurrent: isRendererCurrent,
    onDelta: onDelta,
  );

  /// 为应用内受信任的表格提取入口复用同一保存屏障和可取消生成管线。
  /// 此入口不写入或伪造会话插件授权；调用者仍须提供当前渲染租约。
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
        session.revision != expectedRevision ||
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
        session.revision == expectedRevision &&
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
      prepare: () => _prepareAuxiliaryGeneration(
        session,
        revision: expectedRevision,
        input: input,
        raw: raw,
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
      prepare: () => _prepareAuxiliaryGeneration(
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

  Future<bool> setPluginGrants(
    ChatSessionSettingsToken token,
    Iterable<ChatPluginGrant> values, {
    bool nativeCardRuleAuthorization = false,
  }) async {
    final next = ChatPluginGrant.validated(values);
    final liveSession = currentSession;
    final cardRuleGrants = next.where((grant) => grant.id == 'nyx-card-rules');
    final otherGrantsUnchanged =
        liveSession != null &&
        listEquals(
          liveSession.pluginGrants
              .where((grant) => grant.id != 'nyx-card-rules')
              .toList(),
          next.where((grant) => grant.id != 'nyx-card-rules').toList(),
        );
    final cardRuleApproval =
        nativeCardRuleAuthorization &&
        _attempt != null &&
        identical(_attempt!.session, liveSession) &&
        liveSession != null &&
        otherGrantsUnchanged &&
        cardRuleGrants.length == 1 &&
        cardRuleGrants.single.capabilities.length == 1 &&
        cardRuleGrants.single.capabilities.contains('card.rules') &&
        (!liveSession.pluginGrants.any(
              (grant) => grant.id == 'nyx-card-rules',
            ) ||
            liveSession.pluginGrants
                    .where((grant) => grant.id == 'nyx-card-rules')
                    .single ==
                cardRuleGrants.single);
    if (!isSettingsCurrent(token) || (!canChangeResources && !cardRuleApproval))
      return false;
    final session = currentSession!;
    final previous = session.pluginGrants;
    if (listEquals(previous, next)) return !session.saveFailed;
    final completion = Completer<bool>();
    _pluginGrantSaves[session.id] = completion.future;
    session.pluginGrants = next;
    _changed(session);
    var saved = false;
    try {
      saved = await _trackWrite(_persistence.save(session));
      if (!saved) {
        session.pluginGrants = previous;
        session.changed(DateTime.now().toUtc());
      }
    } finally {
      _pluginGrantSaves.remove(session.id);
      completion.complete(saved);
      if (saved && session.dirty && !_disposed) {
        _persistence.checkpoint(session);
      }
      _notify();
    }
    return saved && isSettingsCurrent(token);
  }

  /// Chooses who the user is in this conversation; null follows the default.
  bool setPersona(ChatSessionSettingsToken token, String? personaId) {
    if (!isSettingsCurrent(token) || !canChangeModel) return false;
    final session = currentSession!;
    if (session.personaId == personaId) return true;
    session.personaId = personaId;
    _personas.apply([session]);
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  /// Picks up personas edited elsewhere, such as in the workshop.
  Future<void> refreshPersonas() async {
    final epoch = _selectionEpoch;
    await _personas.refresh();
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    if (epoch != _selectionEpoch) {
      return;
    }
    _personas.apply(sessions);
    _notify();
  }

  bool setModelTarget(ChatSessionSettingsToken token, ModelTarget? target) {
    if (!isSettingsCurrent(token) || !canChangeModel) return false;
    final session = currentSession!;
    if (session.modelTarget == target) return true;
    session.modelTarget = target;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool get canChangeAppearance =>
      !_committingCardScript &&
      (_nativeMessageWriteSession == null ||
          !identical(currentSession, _nativeMessageWriteSession)) &&
      captureSettings() != null &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      !_acceptanceSaves.containsKey(sessionId);

  Future<bool> setAppearance(
    ChatSessionSettingsToken token,
    ChatAppearanceOverrides? overrides,
  ) async {
    // Never suspend an entire override snapshot across a send-acceptance save.
    if (!isSettingsCurrent(token) || !canChangeAppearance) return false;
    final session = currentSession!;
    if (session.appearanceOverrides == overrides) return true;
    session.appearanceOverrides = overrides;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  ChatSession? get currentSession => _catalog.current;
  String? get sessionId => currentSession?.id;
  CharacterCard? get character => currentSession?.character;
  String get opening => currentSession?.openingText ?? '';

  ChatSessionNote get sessionNote =>
      currentSession?.sessionNote ?? const ChatSessionNote();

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
      _attempt != null || _pluginGeneration != null || _cardGeneration != null;
  final ValueNotifier<List<String>> _nativeRuleNotices = ValueNotifier(
    const [],
  );
  String? _nativeRuleNoticeSessionId;
  ValueListenable<List<String>> get nativeRuleNotices => _nativeRuleNotices;
  String? get nativeRuleNoticeSessionId => _nativeRuleNoticeSessionId;

  bool get impersonating => _attempt?.isImpersonation == true;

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

  Future<void> _load() async {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    final selectionAtLoad = ++_selectionEpoch;
    _settingsEpoch++;
    final pluginStopped = _cancelPluginGeneration();
    final cardStopped = _cancelCardGeneration();
    if (_cancelMemorySummary() || pluginStopped || cardStopped) _notify();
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
    _personas.apply(sessions);
    for (final session in sessions) {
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

  bool canGenerateMemorySummary(ChatSessionSettingsToken token) =>
      _memory != null &&
      isSettingsCurrent(token) &&
      canChangeModel &&
      !autoSummary.running;

  /// [background] 的自动摘要只在消息流变化时失效，输入草稿不打断它。
  MemorySummaryOperation? startMemorySummary(
    ChatSessionSettingsToken token, {
    bool background = false,
  }) {
    if (_memorySummary != null || !canGenerateMemorySummary(token)) return null;
    final memory = _memory!;
    final session = currentSession!;
    final revision = session.revision;
    final stream = session.messageStream;
    final attempt = ChatMemorySummary(session);
    bool current() =>
        identical(_memorySummary?.attempt, attempt) &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        (background
            ? identical(session.messageStream, stream)
            : session.revision == revision) &&
        !busy;
    _memorySummary = (attempt: attempt, isCurrent: current);
    final result = attempt.generate(
      memory: memory,
      connections: _connections,
      generation: _runner.repository,
      resources: resources,
      defaultReplyTokens: _defaultMaxTokens,
      maxRequestBytes: _maxRequestBytes,
      isCurrent: current,
      tokenizerProvider: _tokenizerProvider,
    );
    // 生成失败只交给记忆页；备份等待它退出，不能把失败当作会话写入错误。
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    return MemorySummaryOperation(
      result: result,
      cancel: () {
        if (identical(_memorySummary?.attempt, attempt)) _cancelMemorySummary();
      },
      saveEntries: (entries) async {
        if (!current()) return false;
        await _trackWrite(memory.saveEntries(token.sessionId, entries));
        return true;
      },
    );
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

  bool _cancelMemorySummary() {
    final summary = _memorySummary;
    if (summary == null) return false;
    _memorySummary = null;
    summary.attempt.cancel();
    return true;
  }

  bool get canPreviewPrompt =>
      canChangeModel &&
      !personasUnavailable &&
      (draft.trim().isNotEmpty || draftImages.isNotEmpty);

  ChatPromptPreviewRequest? capturePromptPreview() {
    if (!canPreviewPrompt) return null;
    final live = currentSession!;
    final detached = ChatSession.fromSnapshot(live.snapshot())
      ..persona = live.persona;
    final retry = retryableTurn;
    final previous =
        retry != null &&
            live.restoredTurnId == retry.id &&
            live.draft.trim() == retry.userText.trim()
        ? detached.turns.last
        : null;
    return ChatPromptPreviewRequest(
      session: detached,
      settings: captureSettings()!,
      epoch: ++_previewEpoch,
      generationEpoch: _generationEpoch,
      images: draftImages,
      draftRevision: live.draftRevision,
      previous: previous,
    );
  }

  bool isPromptPreviewCurrent(ChatPromptPreviewRequest request) =>
      isSettingsCurrent(request.settings) &&
      request.epoch == _previewEpoch &&
      request.generationEpoch == _generationEpoch &&
      canPreviewPrompt &&
      currentSession!.revision == request.session.revision &&
      currentSession!.draftRevision == request.draftRevision &&
      currentSession!.persona == request.session.persona &&
      draft == request.session.draft;

  void cancelPromptPreview(ChatPromptPreviewRequest request) {
    if (!_disposed && request.epoch == _previewEpoch) _previewEpoch++;
  }

  /// 立即废弃旧预览；宿主也会在页面构建时替换，因此延后通知监听者。
  void invalidateNativePluginInputs() {
    if (_disposed) return;
    _previewEpoch++;
    scheduleMicrotask(_notify);
  }

  void _checkNativePromptSnapshot(ChatGenerationAttempt attempt) {
    final used = _nativePromptSnapshots[attempt];
    if (used == null || used.isEmpty) return;
    final active = _nativePluginInjections?.call() ?? const [];
    if (used.any(
      (item) => !active.any((current) => identical(current, item)),
    )) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  Future<ChatPromptPreview?> previewCurrentRequest(
    ChatPromptPreviewRequest request,
  ) async {
    if (!isPromptPreviewCurrent(request)) return null;
    final session = request.session;
    final attempt = ChatGenerationAttempt(
      session: session,
      images: request.images,
      text: request.previous?.userText ?? session.draft.trim(),
      retryId: request.previous?.id,
      mode: request.previous == null
          ? ChatGenerationMode.send
          : ChatGenerationMode.retry,
    );
    final inputs = await _loadPromptInputs(
      session,
      attempt,
      dryRun: request.dryRun,
      isCurrent: () => isPromptPreviewCurrent(request),
    );
    if (!isPromptPreviewCurrent(request)) return null;
    // 只读解析与生成相同的候选，仅用于真实分词，不写回轮询游标。
    WorldbookTokenizer? contentTokenizer;
    var imageModelId = '';
    try {
      final configuration = await _connections.loadConfiguration();
      if (!isPromptPreviewCurrent(request)) return null;
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(
          request.previous?.routing?.target ??
              session.modelTarget ??
              configuration.currentTarget,
        ),
        cursors: session.routingCursors,
        retry: request.previous?.routing,
        tokenizerProvider: _tokenizerProvider,
      );
      contentTokenizer =
          allocation?.plan.candidates.firstOrNull?.worldbookTokenizer;
      imageModelId =
          allocation?.plan.candidates.firstOrNull?.connection.modelId ?? '';
    } on Object {
      // 读取失败时预览仍以保守估算给出统计。
    }
    if (!isPromptPreviewCurrent(request)) return null;
    final compiled = await _compileResources(
      session,
      attempt,
      request.previous,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
      tokenizer: contentTokenizer,
    );
    if (!isPromptPreviewCurrent(request)) return null;
    final baseSampling = _resolveSampling(compiled.preset?.sampling);
    final previewSampling =
        request.previous?.sampling ??
        (request.previous == null
            ? session.samplingOverrides.apply(baseSampling)
            : baseSampling);
    final contextBudgetReader = _connections;
    int? modelContextTokens;
    if (compiled.preset?.contextTokens == null &&
        contextBudgetReader is ModelContextBudgetReader) {
      try {
        modelContextTokens = await contextBudgetReader.loadContextTokens();
      } on ModelConfigurationFailure {
        // The read-only preview remains available with the limits it knows.
      }
      if (!isPromptPreviewCurrent(request)) return null;
    }
    final assembled = _assembleNativeRequest(
      session: session,
      compiled: compiled,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
      memoryNote: inputs.memoryNote,
      recall: inputs.recall,
      extraSystemText: inputs.extraSystemText,
      extraNotes: inputs.extraNotes,
      injections: inputs.injections,
      modelContextTokens: modelContextTokens,
      sampling: previewSampling,
      defaultReplyTokens: _defaultMaxTokens,
      maxRequestBytes: _maxRequestBytes,
      throwOnExceeded: false,
      counter: chatTokenCounter(contentTokenizer),
      imageModelId: imageModelId,
    );
    final result = ChatPromptPreview.fromMessages(
      assembled.messages,
      isRetry: request.previous != null,
      assembled: assembled,
    );
    return isPromptPreviewCurrent(request) ? result : null;
  }

  ChatAssembledRequest _assembleNativeRequest({
    required ChatSession session,
    required ChatTurnPlan compiled,
    required List<NyxPromptInjection> injections,
    ChatPromptDryRun? dryRun,
    ChatPromptVariables? promptVariables,
    DepthNote? memoryNote,
    MemoryRecallCandidates? recall,
    String? extraSystemText,
    List<DepthNote> extraNotes = const [],
    List<ChatMessage> trailing = const [],
    int? modelContextTokens,
    SamplingParameters? sampling,
    int defaultReplyTokens = 1024,
    int? maxRequestBytes,
    bool throwOnExceeded = true,
    TextTokenCounter counter = const EstimatedTextTokenCounter(),
    String imageModelId = '',
  }) {
    final sorted = injections.indexed.toList()
      ..sort((a, b) {
        final order = a.$2.order.compareTo(b.$2.order);
        return order == 0 ? a.$1.compareTo(b.$1) : order;
      });
    List<ChatMessage> at(NyxPromptPosition position) => [
      for (final (_, item) in sorted)
        if (item.position == position)
          ChatMessage(
            role: ChatMessageRole.values.byName(item.role),
            content: item.content,
          ),
    ];
    final before = at(NyxPromptPosition.beforePrompt);
    final after = at(NyxPromptPosition.afterPrompt);
    final assembled = assembleBudgetedChatTurnRequest(
      session: session,
      compiled: compiled,
      dryRun: dryRun,
      promptVariables: promptVariables,
      memoryNote: memoryNote,
      recall: recall,
      extraSystemText: extraSystemText,
      extraNotes: extraNotes,
      trailing: [...before, ...after, ...trailing],
      modelContextTokens: modelContextTokens,
      sampling: sampling,
      defaultReplyTokens: defaultReplyTokens,
      maxRequestBytes: maxRequestBytes,
      throwOnExceeded: throwOnExceeded,
      counter: counter,
      imageModelId: imageModelId,
    );
    return ChatAssembledRequest(
      messages: [
        ...before,
        ...assembled.messages.take(
          assembled.messages.length -
              before.length -
              after.length -
              trailing.length,
        ),
        ...after,
        ...trailing,
      ],
      estimatedTokens: assembled.estimatedTokens,
      contentTokens: assembled.contentTokens,
      contentTokensExact: assembled.contentTokensExact,
      keptHistoryMessages: assembled.keptHistoryMessages,
      droppedHistoryMessages: assembled.droppedHistoryMessages,
      droppedExampleBlocks: assembled.droppedExampleBlocks,
      contextTokens: assembled.contextTokens,
      budgetExceeded: assembled.budgetExceeded,
    );
  }

  ChatVariableView _variableView(ChatSession session) => ChatVariableView(
    session,
    identical(session, _variableSession)
        ? _sharedVariables
        : (global: null, character: null),
  );

  VariableSnapshot? readActiveVariableSnapshot(String chatId) {
    final token = captureSettings();
    if (token == null || token.sessionId != chatId) return null;
    return _variableView(currentSession!).snapshot();
  }

  ChatCompatibilityVariables? readCompatibilityVariables(
    ChatSession session,
    Set<String> keys,
  ) {
    if (!identical(currentSession, session) || captureSettings() == null) {
      return null;
    }
    return _variableView(session).compatibility(keys);
  }

  /// 通过当前会话的 guarded 写入路径发布脚本变量候选流。
  /// 候选流由调用方从捕获的旧版本构造；此处不预先修改 live session。
  Future<bool> saveSessionVariables(
    ChatSession session, {
    required ChatMessageStream stream,
    required int expectedRevision,
    required bool Function() isCurrent,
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
    return true;
  }

  Future<void> refreshActiveVariables() async {
    final token = captureSettings();
    final session = currentSession;
    if (token == null || session == null) return;
    final character = session.promptCharacter;
    final read = ++_variableRead;
    final shared = await _variableReader.load(character);
    if (read != _variableRead ||
        !identical(currentSession, session) ||
        !isSettingsCurrent(token) ||
        currentSession!.promptCharacter.id != character.id) {
      return;
    }
    _sharedVariables = shared;
    _sharedCharacterId = character.id;
    _notify();
  }

  Future<
    ({
      ChatPromptVariables variables,
      DepthNote? memoryNote,
      MemoryRecallCandidates? recall,
      String? extraSystemText,
      List<DepthNote> extraNotes,
      List<NyxPromptInjection> injections,
    })
  >
  _loadPromptInputs(
    ChatSession session,
    ChatGenerationAttempt attempt, {
    ChatPromptDryRun? dryRun,
    required bool Function() isCurrent,
    bool includeNativePlugins = true,
  }) async {
    // 在任何异步读取前冻结本轮使用的原生插件输入。
    final native = includeNativePlugins && session.id == sessionId;
    final nativePrompts = List<String>.unmodifiable(
      native ? _nativePluginPrompts?.call() ?? const [] : const [],
    );
    final nativeInjections = List<NyxPromptInjection>.unmodifiable(
      native ? _nativePluginInjections?.call() ?? const [] : const [],
    );
    if (native) {
      _nativePromptSnapshots[attempt] = nativeInjections;
    }
    final nativeVariables = VariableValues(
      native ? _nativePluginVariables?.call() ?? const {} : const {},
    );
    final memory = loadChatMemoryNote(_memory, session.id);
    final recall = loadChatMemoryRecall(
      repository: _memory,
      indexer: _memoryVectors,
      session: session,
      currentInput: attempt.text,
    );
    final shared = await _variableReader.load(session.promptCharacter);
    final note = await memory;
    List<TableDocument> tableDocuments = const [];
    try {
      tableDocuments = await _tables?.listTables(session.id) ?? const [];
    } on MissingPluginException {
      // Unit tests and unsupported runtimes may not have a SQLite plugin.
    } on SqliteStoreException {
      // A local store failure must not prevent ordinary chat.
    } on TableRepositoryException {
      // Invalid, damaged or unavailable table data contributes nothing.
    } on UnsupportedError {
      // Unsupported storage contributes nothing.
    } catch (_) {
      // Repository-specific failures also degrade to an empty table set.
    }
    final tableMessages = session.messageStream;
    final activeSwipesByMessageId = <String, int>{
      for (final message in tableMessages.messages)
        if (!message.hidden) message.id: message.swipeId,
    };
    // 新候选尚未加入消息流；重试和重 roll 不注入被替换回复的表格事实。
    if (!attempt.isContinuation && attempt.retryId != null) {
      for (final link in tableMessages.turnLinks) {
        if (link.state.id == attempt.retryId) {
          activeSwipesByMessageId.remove(link.assistantMessageId);
        }
      }
    }
    final tables = const TablePromptFormatter().format(
      tableDocuments,
      activeSwipesByMessageId: activeSwipesByMessageId,
    );
    var snapshot = ChatVariableView(
      session,
      shared,
    ).snapshot(beforeTurnId: attempt.isContinuation ? null : attempt.retryId);
    if (nativeVariables.entries.isNotEmpty) {
      final address = VariableAddress.chat(session.id);
      snapshot = VariableSnapshot.fromValues(
        revision: snapshot.revision,
        values: {
          ...snapshot.values,
          address: VariableValues({
            ...?snapshot.values[address]?.entries,
            ...nativeVariables.entries,
          }),
        },
      );
    }
    ChatRuleEvaluation? ruleEvaluation;
    final ruleRepository = _rules;
    final nativeCardRules = _nativeCardRules;
    if (isCurrent() && (ruleRepository != null || nativeCardRules != null)) {
      try {
        final stored = await ruleRepository?.loadPack(session.id);
        if (isCurrent()) {
          // 只有成功确认未配置会话规则时才读取卡片默认；卡片规则必须逐会话授权。
          final pack = stored?.pack ?? await nativeCardRules?.call(session);
          var cardRulesAuthorized = stored != null;
          ChatPluginGrant? cardRuleGrant;
          ChatSessionSettingsToken? cardRuleToken;
          if (stored == null && pack != null && isCurrent()) {
            cardRuleToken = captureSettings();
            cardRulesAuthorized =
                cardRuleToken != null &&
                await (_authorizeNativeCardRules?.call(session, pack) ??
                    Future<bool>.value(false));
            if (cardRulesAuthorized && isSettingsCurrent(cardRuleToken!)) {
              final digest = sha256
                  .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(pack))))
                  .toString();
              cardRuleGrant = ChatPluginGrant(
                id: 'nyx-card-rules',
                digest: digest,
                capabilities: const {'ui.render'},
              );
            } else {
              cardRulesAuthorized = false;
            }
          }
          bool cardRuleAuthorizationCurrent() =>
              cardRulesAuthorized &&
              (cardRuleGrant == null ||
                  (cardRuleToken != null &&
                      isPluginGrantActive(cardRuleToken, cardRuleGrant)));
          if (pack != null && cardRuleAuthorizationCurrent() && isCurrent()) {
            final targetTurn = attempt.retryId == null
                ? null
                : session.turns
                      .where((turn) => turn.id == attempt.retryId)
                      .firstOrNull;
            ruleEvaluation = ChatRuleEvaluation.beforeSend(
              pack: pack,
              session: session,
              snapshot: snapshot,
              text: attempt.text,
              swipeIndex: targetTurn?.selectedReply ?? 0,
              isAuthorized: stored != null
                  ? null
                  : cardRuleAuthorizationCurrent,
            );
          }
        }
      } on MissingPluginException {
        // Missing sqflite in tests degrades to ordinary prompt assembly.
      } on SqliteStoreException {
        // A local store failure must not prevent ordinary chat.
      } on UnsupportedError {
        // Unsupported storage contributes nothing.
      } catch (_) {
        // Invalid or unavailable rule data is ignored for this attempt.
      }
    }
    attempt.nativeRules = ruleEvaluation;
    return (
      variables: ChatPromptVariables(
        snapshot:
            ruleEvaluation?.promptSnapshot(snapshot, session.id) ?? snapshot,
        sessionId: session.id,
        characterId: session.promptCharacter.id,
        context: dryRun?.macros ?? session.macros,
      ),
      memoryNote: note,
      recall: await recall,
      injections: nativeInjections,
      extraSystemText: _systemPromptContributions(
        tables,
        ruleEvaluation,
        nativePrompts,
      ),
      extraNotes: [
        ...tables.depthNotes,
        ...?ruleEvaluation?.depthNotes,
        for (final injection in nativeInjections)
          if (injection.position == NyxPromptPosition.inChat)
            (
              depth: injection.depth,
              order: injection.order,
              role: PromptRole.values.byName(injection.role),
              text: injection.content,
            ),
      ],
    );
  }

  String? _systemPromptContributions(
    TablePromptContribution tables,
    ChatRuleEvaluation? rules,
    List<String> nativePrompts,
  ) {
    final before = rules?.systemText(RulePromptPosition.beforeSystem);
    final after = rules?.systemText(RulePromptPosition.afterSystem);
    final contributions = [
      if (before != null && before.trim().isNotEmpty) before,
      if (tables.systemText.trim().isNotEmpty) tables.systemText,
      if (after != null && after.trim().isNotEmpty) after,
      ...nativePrompts.where((text) => text.trim().isNotEmpty),
    ];
    return contributions.isEmpty ? null : contributions.join('\n');
  }

  void _notify({bool draftOnly = false}) {
    if (_disposed) return;
    final summary = _memorySummary;
    if (summary != null && !summary.isCurrent()) {
      _cancelMemorySummary();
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
    if (!identical(session, _variableSession)) {
      _variableSession = session;
      _sharedVariables = (global: null, character: null);
      _sharedCharacterId = session?.promptCharacter.id;
      _variableRead++;
      if (session != null) unawaited(refreshActiveVariables());
    } else if (session != null &&
        session.promptCharacter.id != _sharedCharacterId) {
      // 群聊发言者变化后角色变量属于另一位成员，先清空再按新成员读取。
      _sharedCharacterId = session.promptCharacter.id;
      _sharedVariables = (global: _sharedVariables.global, character: null);
      _variableRead++;
      unawaited(refreshActiveVariables());
    }
    for (final source in _tableExtractionSources.toList()) {
      source.refresh();
    }
    _draftChanges.publish(draft);
    if (!draftOnly) notifyListeners();
    autoSummary.schedule();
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

  Future<void> selectCharacter(CharacterCard character) async {
    final launch = CharacterLaunchRequest.take(character);
    final request = ++_selectionEpoch;
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    characterSelectionError = null;
    // 角色详情页明确要求新对话时，不复用该角色已有会话。
    if (launch?.mode == CharacterLaunchMode.newSession) {
      await _admitNewSession(
        character,
        request,
        consumeUnselectedDraft: false,
        openingIndex: launch!.openingIndex,
      );
      return;
    }
    if (character.id == this.character?.id) {
      _notify();
      return;
    }
    final existing = _catalog.latestFor(character);
    if (existing != null) {
      // Existing history is a frozen snapshot, not an active-library lookup.
      openSession(existing.id);
    } else {
      await _admitNewSession(character, request, consumeUnselectedDraft: false);
    }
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

  Future<bool> forkMessage(ChatMessageTarget target) =>
      _branches.forkMessage(target);

  Future<bool> importSession(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
  }) => _acceptNewSession(
    token,
    snapshot,
    expectedRevision: expectedRevision,
    useLatestCharacter: true,
  );

  Future<bool> _acceptNewSession(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool useLatestCharacter,
  }) => _trackWrite(
    _acceptNewSessionStable(
      token,
      snapshot,
      expectedRevision: expectedRevision,
      useLatestCharacter: useLatestCharacter,
    ),
    reportFailure: false,
  );

  Future<bool> _acceptNewSessionStable(
    ChatSessionSettingsToken token,
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool useLatestCharacter,
  }) async {
    if (!isSettingsCurrent(token) ||
        !canChangeModel ||
        _catalog.find(snapshot.id) != null ||
        currentSession!.revision != expectedRevision ||
        snapshot.character.id != character?.id) {
      return false;
    }
    final previous = currentSession!;
    final request = ++_selectionEpoch;
    bool current() =>
        isSettingsCurrent(token) &&
        request == _selectionEpoch &&
        previous.revision == expectedRevision;
    _savingSessionSettings = true;
    characterSelectionError = null;
    _notify();
    try {
      if (!await _trackWrite(_persistence.save(previous)) || !current()) {
        return false;
      }
      ChatSessionSnapshot? admitted;
      void create(CharacterCard latest) {
        if (!current() || latest.id != snapshot.character.id) return;
        admitted = snapshot.copyWith(
          character: useLatestCharacter ? latest : snapshot.character,
        );
      }

      if (previous.character.isLibraryManaged ||
          snapshot.character.isLibraryManaged) {
        try {
          final repository = _characters;
          final available =
              repository != null &&
              await repository.withAvailableImported(
                snapshot.character.id,
                create,
              );
          if (!available) {
            if (current()) characterSelectionError = '角色已移除或不可用，请重新选择。';
            return false;
          }
        } on Exception {
          if (current()) characterSelectionError = '无法读取角色，请重新选择后重试。';
          return false;
        }
      } else {
        create(snapshot.character);
      }
      final next = admitted;
      if (next == null || !current()) return false;
      await _trackWrite(_catalog.repository.save(next));
      if (_disposed || _retiredAfterRestore) {
        return false;
      }
      // This write was accepted before freezing. Reconcile the catalog even
      // while frozen so a short snapshot cannot leave disk-only sessions.
      final select = current();
      final imported = _catalog.accept(next, select: select);
      if (select) _settingsEpoch++;
      _personas.apply([imported]);
      return true;
    } catch (_) {
      return false;
    } finally {
      _savingSessionSettings = false;
      _notify();
    }
  }

  void openSession(String id) {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    _selectionEpoch++;
    characterSelectionError = null;
    final next = _catalog.find(id);
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        next == null ||
        _persistence.isDeleting(id) ||
        next == currentSession) {
      return;
    }
    _settingsEpoch++;
    final previous = currentSession;
    _stop(notify: false);
    if (previous != null) unawaited(_saveStable(previous));
    _catalog.current = next;
    _notify();
  }

  Future<void> newSession([CharacterCard? character]) async {
    final launch = character == null
        ? null
        : CharacterLaunchRequest.take(character);
    if (launch?.mode == CharacterLaunchMode.resume) {
      return selectCharacter(character!);
    }
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return;
    }
    final request = ++_selectionEpoch;
    final selected = character ?? this.character;
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        selected == null) {
      return;
    }
    characterSelectionError = null;
    await _admitNewSession(
      selected,
      request,
      consumeUnselectedDraft: true,
      openingIndex: launch?.openingIndex ?? 0,
    );
  }

  Future<void> _admitNewSession(
    CharacterCard selected,
    int request, {
    required bool consumeUnselectedDraft,
    int openingIndex = 0,
  }) async {
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready &&
        request == _selectionEpoch;
    CharacterCard? admitted;
    void create(CharacterCard latest) {
      if (!current() || latest.id != selected.id) return;
      admitted = latest;
    }

    if (!selected.isLibraryManaged) {
      create(selected);
    } else {
      try {
        final repository = _characters;
        final available =
            repository != null &&
            await repository.withAvailableImported(selected.id, create);
        if (current() && !available) {
          characterSelectionError = '角色已移除或不可用，请重新选择。';
          _notify();
        }
      } on Exception {
        if (current()) {
          characterSelectionError = '无法读取角色，请重新选择后重试。';
          _notify();
        }
      }
    }
    final latest = admitted;
    if (latest != null && current()) {
      await _startNewSession(
        latest,
        consumeUnselectedDraft: consumeUnselectedDraft,
        request: request,
        openingIndex: openingIndex,
      );
    }
  }

  Future<void> _startNewSession(
    CharacterCard selected, {
    required bool consumeUnselectedDraft,
    required int request,
    int openingIndex = 0,
  }) async {
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    // Frontend metadata is not a regex capability: a library card can carry
    // ordinary text-only scoped rules without any HTML or helper scripts.
    if ((!selected.hasEmbeddedScripts && !selected.isLibraryManaged) ||
        resources == null) {
      _createNewSession(
        selected,
        consumeUnselectedDraft: consumeUnselectedDraft,
        openingIndex: openingIndex,
      );
      return;
    }
    final rules = await _characterScopedRegexRules(selected);
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready &&
        request == _selectionEpoch;
    if (!current()) return;
    final next = _catalog.create(
      selected,
      characterRegexRuleIds: rules.map((rule) => rule.id),
      publish: false,
    );
    _personas.apply([next]);
    try {
      await prepareChatOpening(
        session: next,
        rules: rules,
        matcher: _regexMatcher,
      );
    } on Object {
      if (current()) {
        characterSelectionError = '无法处理开场正则，请检查规则后重试。';
        _notify();
      }
      return;
    }
    if (!current()) return;
    _createNewSession(
      selected,
      consumeUnselectedDraft: consumeUnselectedDraft,
      prepared: next,
      openingIndex: openingIndex,
    );
  }

  void _createNewSession(
    CharacterCard selected, {
    required bool consumeUnselectedDraft,
    ChatSession? prepared,
    int openingIndex = 0,
  }) {
    _settingsEpoch++;
    final previous = currentSession;
    _stop(notify: false);
    if (previous != null) unawaited(_saveStable(previous));
    final next = prepared ?? _catalog.create(selected, publish: false);
    // 越界序号（角色在选择后被改短）保留默认开场白。
    if (openingIndex != 0) next.selectOpening(openingIndex);
    _catalog.publishCreated(next);
    _personas.apply([next]);
    if (consumeUnselectedDraft) _transferDraft(next);
    unawaited(_trackWrite(_persistence.save(next)));
    _notify();
  }

  Future<List<RegexRule>> _characterScopedRegexRules(
    CharacterCard character,
  ) async {
    final repository = resources;
    if (repository == null ||
        (!character.hasEmbeddedScripts && !character.isLibraryManaged)) {
      return const [];
    }
    try {
      final catalog = await repository.read();
      final ordered =
          [
            for (final rule in catalog.regexRules)
              if (rule.scriptType == RegexScriptType.scoped &&
                  rule.enabled &&
                  rule.canExecute &&
                  characterRegexRuleIndex(character.id, rule.id) != null)
                rule,
          ]..sort(
            (a, b) => characterRegexRuleIndex(
              character.id,
              a.id,
            )!.compareTo(characterRegexRuleIndex(character.id, b.id)!),
          );
      // 补导入可能改变目录顺序；新会话仍遵守原卡规则顺序，不改已有会话的选择。
      return ordered.take(32).toList(growable: false);
    } on Exception {
      // A missing catalog must never prevent opening a new conversation.
      return const [];
    }
  }

  void _transferDraft(ChatSession session) {
    if (_unselectedDraft.isEmpty) return;
    // Selecting an existing chat must not silently discard its stored draft.
    if (session.draft.isEmpty) {
      session.draft = _unselectedDraft;
      session.draftRevision++;
      session.restoredTurnId = null;
      _unselectedDraft = '';
      _changed(session);
    }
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
    return _start(session, text.trim(), null, images: draftImages);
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
        return _start(session, user.mes, null, existingUser: user);
      }
      break;
    }
    if (!stream.messages.any(
      (row) => !row.hidden && row.mes.trim().isNotEmpty,
    )) {
      return false;
    }
    return _start(session, '', null, assistantOnly: true);
  }

  bool sendWithCurrentResources() {
    if (!canSend) return false;
    final typed = draft.trim();
    final hasDraft = typed.isNotEmpty || draftImages.isNotEmpty;
    final text = hasDraft ? typed : retryableTurn?.userText;
    if (text == null) return false;
    // 复用已保存用户消息时附件随记录历史发送；新草稿才带上待发图片。
    return _start(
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
    return _start(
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

  bool regenerateLast() {
    if (!canRegenerate) {
      return false;
    }
    final turn = currentSession!.turns.last;
    return _start(
      currentSession!,
      turn.userText,
      turn,
      mode: ChatGenerationMode.regenerate,
    );
  }

  bool continueLast() {
    if (!canContinueLast) return false;
    final session = currentSession!;
    final turn = session.turns.last;
    return _start(
      session,
      turn.userText,
      turn,
      mode: ChatGenerationMode.continueReply,
    );
  }

  bool impersonate() {
    if (!canImpersonate) return false;
    return _start(
      currentSession!,
      _impersonationPrompt(currentSession!),
      null,
      mode: ChatGenerationMode.impersonate,
    );
  }

  String _impersonationPrompt(ChatSession session) {
    final persona = session.persona;
    final description = persona?.description.trim() ?? '';
    final name = persona?.name.trim() ?? 'the user';
    return [
      'Write the next in-character response as the user, in first person as $name.',
      if (description.isNotEmpty) 'User persona: $description',
      'Return only the user\'s dialogue or action; do not speak as the character.',
    ].join('\n');
  }

  bool canSelectReply(String turnId) {
    final current = currentSession;
    final stream = current?.messageStream;
    if (!canSend ||
        !canChangeModel ||
        current == null ||
        stream == null ||
        stream.turnLinks.isEmpty) {
      return false;
    }
    final link = stream.turnLinks.last;
    if (link.state.id != turnId) return false;
    final turn = stream.projectTurns().last;
    return turn.replies.length > 1 &&
        turn.assistantVisibility != ChatMessageVisibility.deleted &&
        turn.status != ChatTurnStatus.generating;
  }

  bool selectReply(String turnId, int index) {
    if (!canSelectReply(turnId)) {
      return false;
    }
    final session = currentSession!;
    final stream = session.messageStream;
    final linkIndex = stream.turnLinks.indexWhere(
      (link) => link.state.id == turnId,
    );
    if (linkIndex < 0 || linkIndex != stream.turnLinks.length - 1) {
      return false;
    }
    final link = stream.turnLinks[linkIndex];
    final previous = stream.projectTurns()[linkIndex];
    if (index < 0 ||
        index >= previous.replies.length ||
        index == previous.selectedReply) {
      return false;
    }
    final messageIndex = stream.indexOfId(link.assistantMessageId);
    final message = stream.messageAt(messageIndex);
    final selectedMessage = message?.selectSwipe(index);
    if (message == null || selectedMessage == null) return false;
    final selected = previous.selectReply(index);
    session.replaceMessageStream(
      stream.copyWith(
        messages: [
          for (final item in stream.messages)
            item.id == selectedMessage.id ? selectedMessage : item,
        ],
        turnLinks: [
          for (var i = 0; i < stream.turnLinks.length; i++)
            if (i == linkIndex)
              ChatTurnLink(
                state: selected,
                userMessageId: link.userMessageId,
                assistantMessageId: link.assistantMessageId,
              )
            else
              stream.turnLinks[i],
        ],
      ),
    );
    // Selection is now the source of the generation banner, including an
    // error left by an empty alternative that was discarded after failing.
    session.failure = selected.failure;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool canDeleteReply(ChatMessageTarget target) =>
      isMessageCurrent(target) &&
      target.part == ChatMessagePart.assistant &&
      target.turn != null &&
      canSelectReply(target.turn!.id);

  bool deleteReply(ChatMessageTarget target) {
    if (!canDeleteReply(target)) {
      return false;
    }
    final session = currentSession!;
    session.replaceMessageStream(
      session.messageStream.removeSelectedReply(target.turn!.id),
    );
    session.failure = session.messageStream.projectTurns().last.failure;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool _start(
    ChatSession session,
    String text,
    ChatTurn? target, {
    ChatGenerationMode mode = ChatGenerationMode.send,
    List<ChatImageAttachment> images = const [],
    ChatMessageRecord? existingUser,
    bool assistantOnly = false,
  }) {
    if (_disposed || _writesFrozen || _retiredAfterRestore) {
      return false;
    }
    _selectionEpoch++;
    _generationEpoch++;
    final attempt = ChatGenerationAttempt(
      session: session,
      text: text,
      retryId: target?.id,
      mode: mode,
      images: images,
      existingUser: existingUser,
      assistantOnly:
          assistantOnly ||
          (target != null &&
              session.messageStream.turnLinks.lastOrNull?.userMessageId ==
                  null),
      continuationPrefix: mode == ChatGenerationMode.continueReply
          ? target!.assistantText
          : '',
    );
    _attempt = attempt; // Synchronous: no double taps before load/save awaits.
    if (!attempt.isImpersonation && session.failure != null) {
      session.failure = null;
      _changed(session);
    }
    _notify();
    final task = _loadAndGenerate(attempt, target);
    late final Future<void> tracked;
    tracked = task.whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    return true;
  }

  bool _current(ChatGenerationAttempt attempt) =>
      !_disposed &&
      !_writesFrozen &&
      !_retiredAfterRestore &&
      identical(_attempt, attempt) &&
      identical(currentSession, attempt.session);

  bool _commitImpersonationDraft(
    ChatGenerationAttempt attempt, {
    bool persist = true,
  }) {
    final session = attempt.session;
    if (_disposed ||
        !identical(_attempt, attempt) ||
        !identical(currentSession, session) ||
        session.draftRevision != attempt.draftRevision) {
      return false;
    }
    final candidate = attempt.takePendingCandidate();
    if (candidate == null) return false;
    session.draft = candidate;
    session.draftRevision++;
    attempt.draftRevision = session.draftRevision;
    session.restoredTurnId = null;
    if (persist) {
      _changed(session);
    } else {
      session.changed(DateTime.now().toUtc());
    }
    return true;
  }

  void _publishImpersonationPreview(ChatGenerationAttempt attempt) {
    if (_impersonationPreviewTimer != null ||
        !_commitImpersonationDraft(attempt)) {
      return;
    }
    // 首批立即显示；窗口内只积累，窗口结束时发布最新完整草稿。
    _impersonationPreviewTimer = Timer(_impersonationPreviewInterval, () {
      _impersonationPreviewTimer = null;
      _publishImpersonationPreview(attempt);
    });
    _notify();
  }

  void _settleImpersonationDraft({bool persist = true}) {
    final attempt = _attempt;
    if (attempt == null || !attempt.isImpersonation) return;
    _impersonationPreviewTimer?.cancel();
    _impersonationPreviewTimer = null;
    // 收尾由调用者统一通知，避免监听器在撤销本轮前重入。
    _commitImpersonationDraft(attempt, persist: persist);
  }

  Future<void> _loadAndGenerate(
    ChatGenerationAttempt attempt,
    ChatTurn? previous,
  ) async {
    try {
      // A stopped pending save still owns its tentative routing allocation.
      final earlierSave = _acceptanceSaves[attempt.session.id];
      if (earlierSave != null) await earlierSave;
      if (!_current(attempt)) return;
      if (previous != null &&
          (attempt.session.turns.isEmpty ||
              attempt.session.turns.last.id != previous.id ||
              attempt.session.turns.last.selectedReply !=
                  previous.selectedReply)) {
        // A rollback can also restore a different candidate under the same turn ID.
        _attempt = null;
        _notify();
        return;
      }
      final configuration = await _connections.loadConfiguration();
      if (!_current(attempt)) return;
      final session = attempt.session;
      // Send as who the user is now, not as who they were when this opened.
      final personasRead = await _personas.refresh();
      if (!_current(attempt)) return;
      if (!personasRead) {
        _fail(
          attempt,
          ChatFailureKind.personaUnavailable,
          ChatTurnStatus.failed,
        );
        return;
      }
      _personas.apply(sessions);
      final target =
          ((attempt.isRetry || attempt.isContinuation)
              ? previous?.routing?.target
              : null) ??
          session.modelTarget ??
          configuration.currentTarget;
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(target),
        cursors: session.routingCursors,
        retry: (attempt.isRetry || attempt.isContinuation)
            ? previous?.routing
            : null,
        tokenizerProvider: _tokenizerProvider,
      );
      if (allocation == null) {
        _fail(attempt, ChatFailureKind.notConfigured, ChatTurnStatus.failed);
        return;
      }
      await _prepareGroupSpeaker(attempt, previous, configuration);
      if (!_current(attempt)) return;
      final inputs = await _loadPromptInputs(
        session,
        attempt,
        isCurrent: () => _current(attempt),
      );
      if (!_current(attempt)) return;
      final compile = await _prepareResourceCompiler(
        session,
        attempt,
        previous,
        promptVariables: inputs.variables,
        // 卡片已保存的楼层已在规范消息流中，无需再次添加到请求末尾。
        includeUserInput:
            attempt.existingUser == null && !attempt.assistantOnly,
      );
      if (!_current(attempt)) return;
      final primary = allocation.plan.candidates.first;
      final primaryTokenizer = primary.worldbookTokenizer;
      final compiled = await compile(primaryTokenizer);
      if (!_current(attempt)) return;

      Future<List<ChatMessage>> assemble(
        ChatTurnPlan plan,
        WorldbookTokenizer? tokenizer, {
        String? imageModelId,
      }) async {
        final hasImages = plan.messages.any((m) => m.images.isNotEmpty);
        final assembled = _assembleNativeRequest(
          session: session,
          compiled: plan,
          imageModelId: imageModelId ?? primary.connection.modelId,
          throwOnExceeded: !hasImages,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          recall: inputs.recall,
          extraSystemText: inputs.extraSystemText,
          extraNotes: inputs.extraNotes,
          injections: inputs.injections,
          modelContextTokens: configuration.contextTokens,
          sampling: attempt.sampling,
          defaultReplyTokens: _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
          counter: chatTokenCounter(tokenizer),
          trailing: attempt.isContinuation
              ? [
                  const ChatMessage(
                    role: ChatMessageRole.system,
                    content: 'Continue the assistant reply from the unfinished prefix. Add only its continuation.',
                  ),
                  ChatMessage(
                    role: ChatMessageRole.assistant,
                    content: attempt.continuationPrefix,
                  ),
                ]
              : const [],
        );
        if (!hasImages) return assembled.messages;
        final reserved = attempt.sampling.omitMaxTokens
            ? 0
            : attempt.sampling.maxTokens ?? _defaultMaxTokens;
        if (assembled.contextTokens != null &&
            assembled.estimatedTokens + reserved > assembled.contextTokens!) {
          throw ChatRequestBudgetExceeded(assembled);
        }
        // 压缩与整包字节判定由传输实现在发送前完成；这里只需确认词元预算。
        return assembled.messages;
      }

      attempt.prepareMessages = (candidate) async {
        if (!_current(attempt)) {
          throw const ChatFailure(ChatFailureKind.interrupted);
        }
        _checkNativePromptSnapshot(attempt);
        if (identical(candidate, primary)) return attempt.messages;
        final tokenizer = candidate.worldbookTokenizer;
        try {
          final plan = identical(tokenizer, primaryTokenizer)
              ? compiled
              : await compile(tokenizer);
          if (!_current(attempt)) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          _checkNativePromptSnapshot(attempt);
          final messages = await assemble(
            plan,
            tokenizer,
            imageModelId: candidate.connection.modelId,
          );
          attempt.rules = plan.rules;
          final timing = attempt.allocatedWorldbookTiming;
          if (timing != null) {
            final checkpoint = WorldbookTimingCheckpoint(
              turnId: timing.turnId,
              before: timing.before,
              after: plan.timing,
            );
            attempt.allocatedWorldbookTiming = checkpoint;
            session.worldbookTiming = checkpoint;
            if (!attempt.isContinuation) {
              attempt.updateReply(
                (reply) => ChatReply(
                  text: reply.text,
                  status: reply.status,
                  failure: reply.failure,
                  routing: reply.routing,
                  resourcePins: plan.pins,
                  sampling: reply.sampling,
                  mvuRanges: reply.mvuRanges,
                ),
              );
            }
            _changed(session);
          }
          return messages;
        } on ChatRequestBudgetExceeded {
          throw const ChatFailure(ChatFailureKind.requestTooLarge);
        } on ChatResourceCompileException catch (failure) {
          throw ChatFailure(switch (failure.kind) {
            ChatResourceCompileFailureKind.missing =>
              ChatFailureKind.resourcesUnavailable,
            ChatResourceCompileFailureKind.changed =>
              ChatFailureKind.resourcesChanged,
            _ => ChatFailureKind.resourceProcessing,
          });
        }
      };
      if (attempt.isImpersonation) {
        attempt.plan = allocation.plan;
        attempt.turnId = _catalog.nextId('draft');
        attempt.rules = compiled.rules;
        attempt.sampling = session.samplingOverrides.apply(
          _resolveSampling(compiled.preset?.sampling),
        );
        attempt.messages = await assemble(compiled, primaryTokenizer);
        _checkNativePromptSnapshot(attempt);
        await runWithUsagePurpose(
          UsagePurpose.chat,
          () => _runner.run(
            attempt: attempt,
            isCurrent: () => _current(attempt),
            onDelta: _notify,
            onReasoningDelta: _notify,
            onCandidateProgress: () => _publishImpersonationPreview(attempt),
            onComplete: () {
              if (!_current(attempt)) return;
              _settleImpersonationDraft();
              _consumeNativePluginEphemeral?.call(
                _nativePromptSnapshots[attempt] ?? const [],
              );
              if (!_current(attempt)) return;
              _attempt = null;
              _notify();
            },
            onFailure: (kind, status) => _fail(attempt, kind, status),
            rewriteReply: attempt.rules.isEmpty
                ? null
                : (text) => _planner.reply(
                    text,
                    attempt.rules,
                    macros: session.macros,
                  ),
          ),
        );
        return;
      }
      // Resolve the whole plan before accepting a user turn, then freeze once.
      attempt.plan = allocation.plan;
      attempt.previousCursors = session.routingCursors;
      attempt.allocatedCursors = allocation.cursors;
      session.routingCursors = allocation.cursors;
      final id = attempt.retryId ?? _catalog.nextId('turn');
      attempt.previousWorldbookTiming = session.worldbookTiming;
      attempt.allocatedWorldbookTiming = WorldbookTimingCheckpoint(
        turnId: id,
        before:
            session.worldbookTiming?.forTurn(attempt.retryId) ??
            const WorldbookTimingState.empty(),
        after: compiled.timing,
      );
      session.worldbookTiming = attempt.allocatedWorldbookTiming;
      attempt.turnId = id;
      attempt.previousTurn = previous;
      attempt.previousRestoredTurnId = session.restoredTurnId;
      attempt.rules = compiled.rules;
      final baseSampling = _resolveSampling(compiled.preset?.sampling);
      // Legacy retries lack a snapshot: retain pinned preset/default behavior, never new overrides.
      final sampling =
          ((attempt.isRetry || attempt.isContinuation)
              ? previous?.sampling
              : null) ??
          (!attempt.isRetry && !attempt.isContinuation
              ? session.samplingOverrides.apply(baseSampling)
              : baseSampling);
      attempt.sampling = sampling;
      final reply = ChatReply(
        text: attempt.continuationPrefix,
        status: ChatTurnStatus.generating,
        routing: ChatTurnRouting.fromPlan(allocation.plan),
        resourcePins: attempt.isContinuation
            ? previous?.resourcePins
            : compiled.pins,
        sampling: sampling,
        // 续写期间只继承旧授权，新的增量要等本次成功完成才发布。
        mvuRanges: attempt.isContinuation && previous != null
            ? previous.replies[previous.selectedReply].mvuRanges
            : const [],
      );
      // Resources read the conversation alone; the prompts around it are
      // laid out only now, by the preset in effect, with token/byte budget pruning.
      try {
        attempt.messages = await assemble(compiled, primaryTokenizer);
        if (!_current(attempt)) {
          attempt.rollbackAllocation();
          return;
        }
        attempt.installPending(reply, userText: compiled.userText);
      } on ChatRequestBudgetExceeded {
        attempt.rollbackPending();
        attempt.rollbackAllocation();
        _fail(attempt, ChatFailureKind.requestTooLarge, ChatTurnStatus.failed);
        return;
      }
      if (attempt.mayClearDraft &&
          session.draftRevision == attempt.draftRevision) {
        session.draft = '';
        session.draftRevision++;
        session.restoredTurnId = null;
        attempt.restoreRevision = session.draftRevision;
      }
      if (attempt.assistantOnly && previous == null) {
        // 新回合不能继承旧回合的重试标记，但输入框原文不变。
        session.restoredTurnId = null;
      }
      session.changed(DateTime.now().toUtc());
      // Install the gate before save() notifies reentrant stop/switch listeners.
      final acceptance = Completer<bool>();
      _acceptanceSaves[session.id] = acceptance.future;
      final saved = _trackWrite(_persistence.save(session));
      _notify();
      // Paid requests start only after the accepted user turn is durable.
      final accepted = await saved;
      if (!accepted && !_retiredAfterRestore) {
        _saveBlocked(attempt);
      }
      _acceptanceSaves.remove(session.id);
      acceptance.complete(accepted);
      if (!accepted) return;
      if (attempt.images.isNotEmpty) _imageDrafts.remove(session.id);
      if (!attempt.assistantOnly &&
          !attempt.isRegeneration &&
          !attempt.isContinuation) {
        _turnEventIdBySession[session.id] = attempt.turnId;
        _turnEventSerialBySession.update(
          session.id,
          (serial) => serial + 1,
          ifAbsent: () => 1,
        );
      }
      _notify();
      // Stop/switch while saving cannot send late.
      if (!_current(attempt)) {
        return;
      }
      _checkNativePromptSnapshot(attempt);
      await runWithUsagePurpose(
        UsagePurpose.chat,
        () => _runner.run(
          attempt: attempt,
          isCurrent: () => _current(attempt),
          onDelta: () {
            _changed(session);
            _notify();
          },
          onReasoningDelta: _notify,
          onComplete: () => _complete(attempt),
          onFailure: (kind, status) => _fail(attempt, kind, status),
          rewriteReply: attempt.rules.isEmpty
              ? null
              : (text) =>
                    _planner.reply(text, attempt.rules, macros: session.macros),
        ),
      );
    } on ChatResourceCompileException catch (failure) {
      if (_current(attempt)) {
        final kind = switch (failure.kind) {
          ChatResourceCompileFailureKind.missing =>
            ChatFailureKind.resourcesUnavailable,
          ChatResourceCompileFailureKind.changed =>
            ChatFailureKind.resourcesChanged,
          _ => ChatFailureKind.resourceProcessing,
        };
        _fail(attempt, kind, ChatTurnStatus.failed);
      }
    } on ModelConfigurationFailure catch (failure) {
      if (_current(attempt)) {
        final kind = switch (failure.kind) {
          ModelConfigurationFailureKind.referenced ||
          ModelConfigurationFailureKind.invalid =>
            ChatFailureKind.notConfigured,
          _ => ChatFailureKind.connectionLoad,
        };
        _fail(attempt, kind, ChatTurnStatus.failed);
      }
    } on ChatFailure catch (failure) {
      if (_current(attempt)) {
        _fail(attempt, failure.kind, ChatTurnStatus.failed);
      }
    } catch (error, stackTrace) {
      debugPrint('Chat generation preparation failed: $error\n$stackTrace');
      if (_current(attempt)) {
        _fail(attempt, ChatFailureKind.connectionLoad, ChatTurnStatus.failed);
      }
    }
  }

  Future<void> _prepareGroupSpeaker(
    ChatGenerationAttempt attempt,
    ChatTurn? previous,
    ModelConfiguration configuration,
  ) async {
    final session = attempt.session;
    final group = session.group;
    if (group == null || attempt.isImpersonation) return;
    ChatGroupMember? member;
    // 重试、替代和续写保留原楼层发言者，不重新抽签。
    if (previous != null) {
      for (final link in session.messageStream.turnLinks) {
        if (link.state.id != previous.id) continue;
        final record = session.messageStream.messageAt(
          session.messageStream.indexOfId(link.assistantMessageId),
        );
        member = group.member(
          record == null ? null : ChatGroupSpeaker.of(record),
        );
        if (member == null || !member.canSpeak) {
          throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
        }
        session.pendingGroupSpeaker = member;
        return;
      }
    }
    // 用户在输入框旁指定的人选优先；手动模式下保持，其他模式只用一轮。
    member = group.manualSpeaker;
    if (member != null && group.turnMode != ChatGroupTurnMode.manual) {
      session.group = group.withManualSpeaker(null);
    } else if (member == null) {
      switch (group.turnMode) {
        case ChatGroupTurnMode.manual:
          break;
        case ChatGroupTurnMode.roundRobin:
          member = group.nextSpeaker(lastSpeakerId: session.lastGroupSpeakerId);
        case ChatGroupTurnMode.modelPicks:
          member = await _pickGroupSpeaker(attempt, group, configuration);
      }
    }
    if (!_current(attempt)) return;
    if (member == null || !member.canSpeak) {
      throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
    }
    session.pendingGroupSpeaker = member;
    _notify();
  }

  Future<ChatGroupMember?> _pickGroupSpeaker(
    ChatGenerationAttempt attempt,
    ChatGroup group,
    ModelConfiguration configuration,
  ) async {
    final candidates = group.modelCandidates;
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.single;
    final session = attempt.session;
    // 小请求前也确认会话可持久化；失败不得发出付费网络请求。
    if (!await _trackWrite(_persistence.save(session)) || !_current(attempt)) {
      throw const ChatFailure(ChatFailureKind.resourcesUnavailable);
    }
    final allocation = ChatRouteAllocation.prepare(
      configuration: configuration.select(
        _decisionTarget(configuration, session),
      ),
      cursors: session.routingCursors,
      tokenizerProvider: _tokenizerProvider,
    );
    ChatGroupMember? selected;
    if (allocation != null) {
      final selector = ChatGroupSpeakerSelector(_runner.repository);
      _groupSpeakerSelector = selector;
      try {
        selected = await runWithUsagePurpose(
          UsagePurpose.chat,
          () => selector.select(
            connection: allocation.plan.candidates.first.connection,
            candidates: candidates,
            recentLines: _groupSelectionLines(session, attempt.text),
          ),
        );
      } finally {
        if (identical(_groupSpeakerSelector, selector))
          _groupSpeakerSelector = null;
      }
    }
    if (!_current(attempt)) return null;
    // 选人失败、非法结果或取消都不冒充成功，也不静默改用任意角色。
    return selected;
  }

  List<String> _groupSelectionLines(ChatSession session, String input) {
    final records = session.messageStream.messages
        .where((message) => !message.hidden && message.mes.trim().isNotEmpty)
        .toList();
    final start = (records.length - 8).clamp(0, records.length);
    String short(String text) =>
        text.length <= 1000 ? text : text.substring(0, 1000);
    return [
      for (final message in records.skip(start))
        '${message.name}: ${short(message.mes)}',
      if (input.trim().isNotEmpty)
        '${session.persona?.name ?? 'User'}: ${short(input)}',
    ];
  }

  /// 插件辅助生成的目标：决策用途单独指定的连接优先，其次是会话模型，
  /// 最后是当前目标，与翻译和记忆摘要的优先级一致。
  static ModelTarget? _decisionTarget(
    ModelConfiguration configuration,
    ChatSession session,
  ) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.decision];
    if (assigned != null && configuration.contains(assigned)) return assigned;
    return session.modelTarget ?? configuration.currentTarget;
  }

  Future<ChatAuxiliaryGenerationInput> _prepareAuxiliaryGeneration(
    ChatSession session, {
    required int revision,
    required String input,
    required List<ChatMessage>? raw,
    required bool Function() isCurrent,
  }) async {
    void checkCurrent() {
      if (!isCurrent()) throw const ChatFailure(ChatFailureKind.interrupted);
    }

    try {
      checkCurrent();
      final configuration = await _connections.loadConfiguration();
      checkCurrent();
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(
          _decisionTarget(configuration, session),
        ),
        cursors: session.routingCursors,
        tokenizerProvider: _tokenizerProvider,
      );
      if (allocation == null) {
        throw const ChatFailure(ChatFailureKind.notConfigured);
      }
      final contentTokenizer =
          allocation.plan.candidates.first.worldbookTokenizer;
      final counter = chatTokenCounter(contentTokenizer);
      if (raw != null) {
        // 显式顺序不读取角色提示词、历史、记忆或世界书。路由始终由宿主选择。
        final sampling = session.samplingOverrides.apply(
          _resolveSampling(null),
        );
        final budget = ChatRequestBudget(
          contextTokens: configuration.contextTokens,
          replyTokens: sampling.omitMaxTokens
              ? 0
              : sampling.maxTokens ?? _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
        );
        final tokens = budget.promptTokens;
        final bytes = budget.maxRequestBytes;
        if ((tokens != null &&
                countRequestTokens(
                      raw.map((m) => m.content),
                      counter: counter,
                    ).total.value >
                    tokens) ||
            (bytes != null && estimateChatRequestBytes(raw) > bytes)) {
          throw const ChatFailure(ChatFailureKind.requestTooLarge);
        }
        return ChatAuxiliaryGenerationInput(
          revision: revision,
          plan: allocation.plan,
          messages: const [],
          sampling: sampling,
        );
      }
      final personasRead = await _personas.refresh();
      checkCurrent();
      if (!personasRead) {
        throw const ChatFailure(ChatFailureKind.personaUnavailable);
      }
      final snapshot = ChatSession.fromSnapshot(session.snapshot());
      _personas.apply([snapshot]);
      final attempt = ChatGenerationAttempt(
        session: snapshot,
        text: input,
        retryId: null,
      );
      final inputs = await _loadPromptInputs(
        snapshot,
        attempt,
        isCurrent: isCurrent,
        includeNativePlugins: false,
      );
      checkCurrent();
      final compiled = await _compileResources(
        snapshot,
        attempt,
        null,
        promptVariables: inputs.variables,
        includeUserInput: input.isNotEmpty,
        tokenizer: contentTokenizer,
      );
      checkCurrent();
      final sampling = snapshot.samplingOverrides.apply(
        _resolveSampling(compiled.preset?.sampling),
      );
      return ChatAuxiliaryGenerationInput(
        revision: revision,
        plan: allocation.plan,
        sampling: sampling,
        messages: assembleChatTurnRequest(
          session: snapshot,
          compiled: compiled,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          recall: inputs.recall,
          extraSystemText: inputs.extraSystemText,
          extraNotes: inputs.extraNotes,
          modelContextTokens: configuration.contextTokens,
          sampling: sampling,
          defaultReplyTokens: _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
          counter: counter,
        ),
      );
    } on ChatRequestBudgetExceeded {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    } on ChatResourceCompileException catch (failure) {
      throw ChatFailure(switch (failure.kind) {
        ChatResourceCompileFailureKind.missing =>
          ChatFailureKind.resourcesUnavailable,
        ChatResourceCompileFailureKind.changed =>
          ChatFailureKind.resourcesChanged,
        _ => ChatFailureKind.resourceProcessing,
      });
    } on ModelConfigurationFailure catch (failure) {
      throw ChatFailure(switch (failure.kind) {
        ModelConfigurationFailureKind.referenced ||
        ModelConfigurationFailureKind.invalid => ChatFailureKind.notConfigured,
        _ => ChatFailureKind.connectionLoad,
      });
    }
  }

  Future<ChatTurnPlan> _compileResources(
    ChatSession session,
    ChatGenerationAttempt attempt,
    ChatTurn? previous, {
    ChatPromptDryRun? dryRun,
    required ChatPromptVariables promptVariables,
    bool includeUserInput = true,
    WorldbookTokenizer? tokenizer,
  }) async {
    final compile = await _prepareResourceCompiler(
      session,
      attempt,
      previous,
      dryRun: dryRun,
      promptVariables: promptVariables,
      includeUserInput: includeUserInput,
    );
    return compile(tokenizer);
  }

  /// 冻结本轮历史、资源目录和计时起点，每个候选只替换精确分词器。
  Future<Future<ChatTurnPlan> Function(WorldbookTokenizer?)>
  _prepareResourceCompiler(
    ChatSession session,
    ChatGenerationAttempt attempt,
    ChatTurn? previous, {
    ChatPromptDryRun? dryRun,
    required ChatPromptVariables promptVariables,
    required bool includeUserInput,
  }) async {
    final messageBoundary = ChatTurn(
      id: previous?.id ?? '__pending-resources__',
      userText: attempt.text,
    );
    final history = session.historyFor(
      messageBoundary,
      variables: promptVariables.macros,
      templateVariables: promptVariables.template,
    );
    if (attempt.images.isNotEmpty && history.isNotEmpty) {
      final last = history.last;
      history[history.length - 1] = ChatMessage(
        role: last.role,
        content: last.content,
        images: attempt.images,
      );
    }
    final messages = includeUserInput
        ? history
        : history.take(history.length - 1).toList(growable: false);
    if (attempt.assistantOnly && messages.isEmpty) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    final messageCount = messages.length;
    var seed = messageCount;
    for (final unit in session.id.codeUnits) {
      seed = (seed * 31 + unit) & 0x7fffffff;
    }
    final selection = session.resources;
    final pins = (attempt.isRetry || attempt.isContinuation)
        ? previous?.resourcePins ?? const []
        : null;
    Future<ChatTurnPlan> plain(WorldbookTokenizer? _) async =>
        ChatTurnPlan.plain(messages);
    if (pins != null && pins.isEmpty) return plain;
    final timing =
        session.worldbookTiming?.forTurn(
          attempt.isContinuation ? null : attempt.retryId,
        ) ??
        const WorldbookTimingState.empty();
    final worldbookSettings = session.worldbookSettings.effective;
    final macros = dryRun?.macros ?? session.macros;
    ResourceCatalogSnapshot catalog;
    try {
      if (resources == null) {
        if (selection.presetMode == ChatPresetMode.selected ||
            selection.worldbookIds.isNotEmpty ||
            selection.regexRuleIds.isNotEmpty ||
            (pins?.isNotEmpty ?? false)) {
          throw const ChatResourceCompileException(
            ChatResourceCompileFailureKind.missing,
            'Resource catalog unavailable',
          );
        }
        return plain;
      }
      // Project only the preset this attempt resolves. A retry without a
      // preset pin must not fall back to the shared default; the planner still
      // validates every pin and revision after this detached projection.
      final presetId = pins != null
          ? pins.where((pin) => pin.kind == ResourceKind.preset).firstOrNull?.id
          : selection.presetMode == ChatPresetMode.selected
          ? selection.presetId
          : null;
      catalog = await resources!.loadForCharacter(
        characterId: session.promptCharacter.id,
        presetId: presetId,
        useDefaultPreset:
            pins == null && selection.presetMode == ChatPresetMode.inherit,
        generationMode: attempt.promptMode,
      );
    } on ChatResourceCompileException {
      rethrow;
    } catch (_) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.missing,
        'Resource catalog unavailable',
      );
    }
    return (tokenizer) => _planner.plan(
      catalog: catalog,
      selection: selection,
      messages: messages,
      retryPins: pins,
      generationMode: attempt.promptMode,
      rewriteUserMessage: attempt.mode == ChatGenerationMode.send,
      hasCurrentUserMessage: includeUserInput,
      character: session.promptCharacter,
      timing: timing,
      messageCount: messageCount,
      worldbookSettings: worldbookSettings,
      random: dryRun?.worldbookRandom ?? Random(seed),
      macros: macros,
      promptVariables: promptVariables,
      tokenizer: tokenizer,
    );
  }

  void _saveBlocked(ChatGenerationAttempt attempt) {
    final session = attempt.session;
    attempt.rollbackAllocation();
    attempt.rollbackPending();
    attempt.restoreAfterBlockedSave();
    session.pendingGroupSpeaker = null;
    session.changed(DateTime.now().toUtc());
    if (identical(_attempt, attempt)) _attempt = null;
    _notify(); // Explicit retry-save only; never auto-generates or retries IO.
  }

  void _fail(
    ChatGenerationAttempt attempt,
    ChatFailureKind kind,
    ChatTurnStatus status,
  ) {
    debugPrint('chat generation failed: $kind');
    if (!_current(attempt)) return;
    if (attempt.isImpersonation) {
      _settleImpersonationDraft();
      _attempt = null;
      _notify();
      return;
    }
    attempt.session.failure = kind;
    attempt.updateReply(
      (reply) =>
          reply.withReply(text: reply.text, status: status, failure: kind),
    );
    attempt.restoreDraft();
    _finish(attempt);
  }

  void _complete(ChatGenerationAttempt attempt) {
    if (!_current(attempt)) {
      return;
    }
    final completedTurn = attempt.turn;
    if (completedTurn == null ||
        completedTurn.status != ChatTurnStatus.complete) {
      return;
    }
    final session = attempt.session;
    session.releaseReplyVariables(
      completedTurn,
      prefix: attempt.continuationPrefix,
    );
    try {
      final notices =
          attempt.nativeRules?.complete(session, completedTurn) ?? const [];
      if (identical(currentSession, session)) {
        _nativeRuleNoticeSessionId = session.id;
        _nativeRuleNotices.value = List.unmodifiable(notices);
      }
    } catch (_) {
      // Rule state is auxiliary and must never turn a successful reply into failure.
    }
    _completedReplyTurnIdBySession[session.id] = completedTurn.id;
    _completedReplySerialBySession.update(
      session.id,
      (serial) => serial + 1,
      ifAbsent: () => 1,
    );
    _consumeNativePluginEphemeral?.call(
      _nativePromptSnapshots[attempt] ?? const [],
    );
    // The app restored this draft for a reply that is now regenerated. Text
    // typed since then has already dropped the marker and stays untouched.
    if (attempt.isRegeneration && session.restoredTurnId == attempt.turnId) {
      session.draft = '';
      session.draftRevision++;
      session.restoredTurnId = null;
    }
    _finish(attempt);
    unawaited(
      scheduleChatMemoryIndex(
        repository: _memory,
        indexer: _memoryVectors,
        session: session,
      ),
    );
  }

  void _finish(ChatGenerationAttempt attempt) {
    if (!_current(attempt)) return;
    attempt.discardEmptyRegeneration();
    attempt.session.pendingGroupSpeaker = null;
    _attempt = null;
    attempt.operation?.cancel();
    _changed(attempt.session, immediate: true);
    _notify();
  }

  void stop() => _stop(notify: true, persist: !_writesFrozen);

  void _stop({required bool notify, bool persist = true}) {
    _groupSpeakerSelector?.cancel();
    _groupSpeakerSelector = null;
    final stoppedPlugin = _cancelPluginGeneration();
    final stoppedCard = _cancelCardGeneration();
    final attempt = _attempt;
    if (attempt == null) {
      if ((stoppedPlugin || stoppedCard) && notify) _notify();
      return;
    }
    _settleImpersonationDraft(persist: persist);
    attempt.session.pendingGroupSpeaker = null;
    _attempt = null;
    if (attempt.isImpersonation) {
      attempt.operation?.cancel();
      if (notify) _notify();
      return;
    }
    attempt.updateReply(
      (reply) => reply
          .withReply(text: reply.text, status: ChatTurnStatus.stopped)
          .withRouting(reply.routing?.stopPending()),
    );
    attempt.restoreDraft();
    attempt.discardEmptyRegeneration();
    attempt.operation?.cancel();
    final pendingSave = _acceptanceSaves[attempt.session.id];
    if (pendingSave == null) {
      if (persist) {
        _changed(attempt.session, immediate: true);
      } else {
        attempt.session.changed(DateTime.now().toUtc());
      }
    } else {
      attempt.session.changed(DateTime.now().toUtc());
      if (persist) {
        unawaited(
          _trackWrite(
            _saveAfterAcceptance(attempt.session, attempt.turnId, pendingSave),
          ),
        );
      }
    }
    if (notify) _notify();
  }

  Future<void> _saveAfterAcceptance(
    ChatSession session,
    String? pendingTurnId,
    Future<bool> saved,
  ) async {
    if (await saved) {
      // A stopped turn only survives if its original acceptance was durable.
      if (!_writesFrozen &&
          !_retiredAfterRestore &&
          pendingTurnId != null &&
          session.turns.any((turn) => turn.id == pendingTurnId)) {
        await _trackWrite(_persistence.save(session));
      }
    }
  }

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

  Future<bool> retrySave([String? id]) async {
    final session = id == null ? currentSession : _catalog.find(id);
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        session == null) {
      return false;
    }
    final saved = _saveStable(session);
    _notify();
    return saved;
  }

  /// Returns false while frozen/retired or when a pending write failed.
  /// 只有持有冻结租约的操作可写入最后一个检查点。
  Future<bool> flush() => _flush();

  Future<bool> _flush({bool forBackup = false}) async {
    bool blocked() =>
        _retiredAfterRestore || (_backupWritesFrozen && !forBackup);
    if (blocked()) {
      return false;
    }
    var pendingFailed = false;
    try {
      await ready;
    } catch (_) {
      pendingFailed = true;
    }
    try {
      while (_catalogLoads.isNotEmpty) {
        final pending = List<Future<void>>.of(_catalogLoads);
        await Future.wait(pending);
        _catalogLoads.removeAll(pending);
      }
    } catch (_) {
      pendingFailed = true;
    }
    try {
      while (_inFlightWrites.isNotEmpty ||
          _acceptanceSaves.isNotEmpty ||
          _pluginGrantSaves.isNotEmpty) {
        final pendingWrites = List<Future<void>>.of(_inFlightWrites);
        await Future.wait([
          ...pendingWrites,
          for (final save in _acceptanceSaves.values) save.then<void>((_) {}),
          for (final save in _pluginGrantSaves.values) save.then<void>((_) {}),
        ]);
        _inFlightWrites.removeAll(pendingWrites);
      }
      // Timer checkpoints are owned by persistence rather than _trackWrite.
      // Even a different session's failure must not skip these pending writes.
      await _persistence.drainAccepted();
      if (pendingFailed ||
          blocked() ||
          (_backupWritesFrozen &&
              (_drainWriteFailed ||
                  sessions.any((session) => session.saveFailed)))) {
        return false;
      }
      final flushed = await _persistence.flush(
        sessions,
        allowPaused: forBackup,
      );
      return flushed;
    } catch (_) {
      return false;
    }
  }

  @override
  void pauseForBackup() {
    if (_retiredAfterRestore || _backupWritesFrozen) {
      return;
    }
    // 冻结前落定已接收的末批；冻结后的写入仍由备份排空负责。
    _settleImpersonationDraft(persist: false);
    _backupWritesFrozen = true;
    _drainWriteFailed = false;
    _settingsEpoch++;
    _selectionEpoch++;
    _generationEpoch++;
    _persistence.pauseForBackup();
    _stop(notify: false, persist: false);
    _cancelMemorySummary();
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
    final saved = await _flush(forBackup: true);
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
      if (!await _flush()) {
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
    _stop(notify: false, persist: false);
    _cancelMemorySummary();
    _notify();
  }

  @override
  void dispose() {
    if (_disposeStarted) {
      return;
    }
    _settleImpersonationDraft();
    _disposeStarted = true;
    _disposed = true;
    for (final source in _tableExtractionSources.toList()) {
      source.dispose();
    }
    _tableExtractionSources.clear();
    for (final cancel in _nativeRawOperations.toList()) {
      cancel();
    }
    _previewEpoch++;
    unawaited(_resourcePreviewChanges?.cancel());
    unawaited(_tableChanges?.cancel());
    _cancelMemorySummary();
    _stop(notify: false, persist: !_writesFrozen && !_retiredAfterRestore);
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
    _nativeRuleNotices.dispose();
    super.dispose();
  }
}
