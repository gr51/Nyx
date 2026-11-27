// 协调会话、替代回复与可取消生成，支持备份冻结排空和恢复后旧实例退役。
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/services/table_prompt_formatter.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_host.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import '../../domain/services/chat_resource_compiler.dart';
import '../../domain/services/chat_turn_planner.dart';

import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_summary_draft.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/domain/services/chat_memory_note.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';

import '../../domain/models/chat_appearance_overrides.dart';
import '../../domain/models/chat_character_overrides.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message_part.dart';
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
import '../../domain/services/chat_prompt_dry_run.dart';
import '../../domain/services/chat_prompt_parts.dart';
import '../../domain/variables/chat_prompt_variables.dart';
import '../../domain/variables/global_variable_repository.dart';
import '../../domain/variables/variable_snapshot.dart';
import 'chat_prompt_preview_request.dart';
import 'chat_shared_variable_reader.dart';
import 'chat_variable_view.dart';
import 'chat_request_assembly.dart';
import '../../domain/models/chat_worldbook_settings.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/repositories/chat_session_repository.dart';
import '../../domain/services/chat_message_editor.dart';
import '../../domain/services/chat_session_fork.dart';
import '../../domain/services/chat_batch_visibility.dart';
import '../../domain/services/chat_route_allocation.dart';
import 'chat_generation_attempt.dart';
import 'chat_generation_runner.dart';
import 'chat_plugin_generation.dart';
import '../../domain/services/chat_request_byte_estimator.dart';
import 'chat_message_edit.dart';
import 'chat_message_target.dart';
import 'chat_persona_binding.dart';
import 'chat_session_catalog.dart';
import 'chat_session_persistence.dart';
import 'chat_session_settings_token.dart';

final class ChatViewModel extends ChangeNotifier
    implements BackupWriterLifecycleOwner {
  ChatViewModel({
    required this._connections,
    required ChatGenerationRepository generation,
    required ChatSessionRepository sessions,
    CharacterCard? initialCharacter,
    this._characters,
    this.resources,
    RegexMatcher? regexMatcher,
    PersonaRepository? personas,
    MemoryRepository? memory,
    TableRepository? tables,
    GlobalVariableRepository? globalVariables,
    bool Function()? canUseNativeRuntime,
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
       _memory = memory,
       _canUseNativeRuntime = canUseNativeRuntime,
       _tables = tables {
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
  final CharacterRepository? _characters;
  final ResourceCatalogRepository? resources;
  final ChatGenerationRunner _runner;
  final int _defaultMaxTokens;
  final int? _maxRequestBytes;
  final ChatTurnPlanner _planner;
  final RegexMatcher? _regexMatcher;
  final ChatPersonaBinding _personas;
  final MemoryRepository? _memory;
  final bool Function()? _canUseNativeRuntime;
  final TableRepository? _tables;
  StreamSubscription<TableChangeEvent>? _tableChanges;
  String? _tableSessionId;
  late final ChatSharedVariableReader _variableReader;
  ChatSession? _variableSession;
  ChatSharedVariables _sharedVariables = (global: null, character: null);
  int _variableRead = 0;
  late final ChatSessionCatalog _catalog;
  late final ChatSessionPersistence _persistence;
  late final Future<void> ready;
  ChatGenerationAttempt? _attempt;
  ChatPluginGeneration? _pluginGeneration;
  ({ChatMemorySummary attempt, bool Function() isCurrent})? _memorySummary;
  final Map<String, Future<bool>> _acceptanceSaves = {};
  final Map<String, Future<bool>> _pluginGrantSaves = {};
  final Set<Future<void>> _inFlightWrites = {};
  final Set<Future<void>> _generationTasks = {};
  final Set<Future<void>> _catalogLoads = {};
  bool _disposed = false;
  bool _disposeStarted = false;
  bool _backupWritesFrozen = false;
  Completer<void>? _runtimeSwitch;
  bool get _writesFrozen => _backupWritesFrozen || _runtimeSwitch != null;
  bool _loadNeedsApply = false;
  bool _drainWriteFailed = false;
  bool _retiredAfterRestore = false;
  String _unselectedDraft = '';
  int _previewEpoch = 0;
  StreamSubscription<void>? _resourcePreviewChanges;
  CharacterCard? _pendingInitialCharacter;
  int _settingsEpoch = 0;
  int _generationEpoch = 0;
  int _selectionEpoch = 0;
  String? characterSelectionError;
  bool _editingMessage = false;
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

  bool get canChangeModel =>
      captureSettings() != null &&
      !busy &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_persistence.isDeleting(sessionId!) &&
      !_acceptanceSaves.containsKey(sessionId) &&
      !_pluginGrantSaves.containsKey(sessionId);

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
    return ChatMessageTarget(
      session: token,
      generation: _generationEpoch,
      part: part,
      visibility: visibility,
      original: original,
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
    return current != null &&
        identical(current.turn, target.turn) &&
        current.visibility == target.visibility &&
        current.original == target.original;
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
      final index = session.turns.indexOf(target.turn!);
      final next = target.turn!.withVisibility(
        user: target.part == ChatMessagePart.user ? value : null,
        assistant: target.part == ChatMessagePart.assistant ? value : null,
      );
      if (value == ChatMessageVisibility.deleted) {
        if (session.restoredTurnId == next.id) session.restoredTurnId = null;
        if (index == session.turns.length - 1) session.failure = null;
      }
      // Keep physical turn identity for resource timing and future history links.
      session.turns[index] = next;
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
    session.turns
      ..clear()
      ..addAll(result.turns);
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
    return ChatMessageEdit(
      settings: captureSettings()!,
      generation: _generationEpoch,
      part: part,
      original: text,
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
    return edit.part == ChatMessagePart.opening
        ? session.openingVisibility != ChatMessageVisibility.deleted &&
              session.opening == edit.original
        : session.turns.any((turn) => identical(turn, edit.turn));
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
        final index = session.turns.indexOf(edit.turn!);
        final turn = edit.turn!;
        session.turns[index] = edit.part == ChatMessagePart.user
            ? turn.withText(userText: rewritten)
            : turn.replaceReply(turn.replies[turn.selectedReply].withEditedText(rewritten));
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
      currentSession!.turns.isEmpty &&
      currentSession!.openingVisibility != ChatMessageVisibility.deleted &&
      currentSession!.openingChoices.length > 1;

  bool selectOpening(ChatSessionSettingsToken token, int index) {
    if (!isSettingsCurrent(token) || !canChangeOpening) return false;
    final session = currentSession!;
    final previous = session.opening;
    if (!session.selectOpening(index)) return false;
    if (session.opening == previous) return true;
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

  bool isPluginGrantActive(
    ChatSessionSettingsToken token,
    ChatPluginGrant grant,
  ) =>
      isSettingsCurrent(token) &&
      !_pluginGrantSaves.containsKey(token.sessionId) &&
      currentSession!.pluginGrants.contains(grant);

  bool canStartPluginGeneration(ChatSessionSettingsToken token, ChatPluginGrant grant) =>
      grant.capabilities.contains('chat.generate') &&
      isPluginGrantActive(token, grant) &&
      canChangeModel && _memorySummary == null;

  ChatPluginGenerationOperation? startPluginGeneration({
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required String instanceId,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) => _startPluginGeneration(
    token: token,
    grant: grant,
    instanceId: instanceId,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: rawMessages,
    isRendererCurrent: isRendererCurrent,
    onDelta: onDelta,
  );

  /// 为应用内受信任的表格提取入口复用同一保存屏障和可取消生成管线。
  /// 此入口不写入或伪造会话插件授权；调用者仍须提供当前渲染租约。
  ChatPluginGenerationOperation? startBuiltinTableGeneration({
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required String input,
    required bool Function() isRendererCurrent,
  }) => _startPluginGeneration(
    token: token,
    grant: _builtinTableGenerationGrant,
    instanceId: 'table-extraction:${token.epoch}',
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: [ChatMessage(role: ChatMessageRole.user, content: input)],
    isRendererCurrent: isRendererCurrent,
    trustedBuiltin: true,
  );

  ChatPluginGenerationOperation? _startPluginGeneration({
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required String instanceId,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
    bool trustedBuiltin = false,
  }) {
    final session = currentSession;
    final canGenerate = trustedBuiltin
        ? isSettingsCurrent(token) && canChangeModel && _memorySummary == null
        : canStartPluginGeneration(token, grant);
    if (session == null || session.revision != expectedRevision ||
        !canGenerate || !isRendererCurrent()) {
      return null;
    }
    final raw = rawMessages == null ? null : List<ChatMessage>.unmodifiable(rawMessages);
    late final ChatPluginGeneration job;
    bool current() => identical(_pluginGeneration, job) &&
        identical(currentSession, session) && session.revision == expectedRevision &&
        (trustedBuiltin
            ? isSettingsCurrent(token)
            : isPluginGrantActive(token, grant)) &&
        isRendererCurrent();
    job = ChatPluginGeneration(
      scope: KernelGenerationScope(
        sessionId: session.id,
        frameId: instanceId,
        epoch: token.epoch,
        capability: grant,
        targetTurnId: session.turns.lastOrNull?.id ?? 'opening',
      ),
      revision: expectedRevision,
      repository: _runner.repository,
      current: current,
      flush: () async => session.dirty ? await _saveStable(session) : !session.saveFailed,
      prepare: (includeHistory) => _preparePluginGeneration(
        session,
        revision: expectedRevision,
        input: input,
        raw: includeHistory ? null : raw,
        isCurrent: current,
      ),
    );
    _pluginGeneration = job;
    _generationEpoch++;
    _notify();
    final result = job.run(rawMessages: raw, onDelta: onDelta).whenComplete(() {
      if (identical(_pluginGeneration, job)) {
        _pluginGeneration = null;
        _notify();
      }
    });
    late final Future<void> tracked;
    tracked = result.then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    return ChatPluginGenerationOperation(
      result: result,
      cancel: () {
        if (identical(_pluginGeneration, job) && _cancelPluginGeneration()) _notify();
      },
    );
  }

  static final _builtinTableGenerationGrant = ChatPluginGrant(
    id: 'nyx-table-extraction',
    digest: '0' * 64,
    capabilities: const {'chat.generate'},
  );

  bool _cancelPluginGeneration() {
    final job = _pluginGeneration;
    if (job == null) return false;
    _pluginGeneration = null;
    job.cancel();
    return true;
  }

  Future<bool> setPluginGrants(
    ChatSessionSettingsToken token,
    Iterable<ChatPluginGrant> values,
  ) async {
    if (!isSettingsCurrent(token) || !canChangeResources) return false;
    final next = ChatPluginGrant.validated(values);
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
  String get draft => currentSession?.draft ?? _unselectedDraft;
  List<ChatTurn> get turns => List.unmodifiable(currentSession?.turns ?? []);
  List<ChatSession> get sessions => _catalog.sessions;
  bool get loading => _catalog.loading;
  bool get loadFailed => _catalog.loadFailed;
  bool get hasUnreadableRecords => _catalog.hasUnreadableRecords;
  bool get busy => _attempt != null || _pluginGeneration != null;
  bool get canSwitchRuntime => canChangeModel && _memorySummary == null;

  /// 从空闲检查到切换结束持有同一个写租约，避免生成或会话切换抢占。
  Future<T?> withRuntimeSwitch<T>(
    ChatSessionSettingsToken token,
    Future<T> Function(Future<void> Function() freeze) operation,
  ) async {
    if (!isSettingsCurrent(token) || !canSwitchRuntime) return null;
    final session = currentSession!;
    final lease = Completer<void>();
    _runtimeSwitch = lease;
    _settingsEpoch++;
    _selectionEpoch++;
    _generationEpoch++;
    try {
      _notify();
      return await operation(() async {
        if (!identical(currentSession, session) ||
            !await _flush(forRuntimeSwitch: true) ||
            _disposed ||
            _backupWritesFrozen ||
            !identical(currentSession, session)) {
          throw StateError('无法保存当前会话');
        }
      });
    } finally {
      _runtimeSwitch = null;
      lease.complete();
      _notify();
    }
  }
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
      (_canUseNativeRuntime?.call() ?? true) &&
      _catalog.ready &&
      !busy &&
      character != null &&
      !_persistence.isDeleting(sessionId!) &&
      !_editingMessage &&
      !_savingSessionSettings &&
      !_pluginGrantSaves.containsKey(sessionId);

  bool get canContinueLast {
    final current = currentSession;
    if (!canSend || current == null || current.turns.isEmpty) return false;
    final turn = current.turns.last;
    return turn.userVisibility.includedInHistory &&
        turn.assistantVisibility.includedInHistory &&
        turn.assistantText.isNotEmpty &&
        (turn.status == ChatTurnStatus.complete ||
            turn.status == ChatTurnStatus.truncated) &&
        turn.assistantText.length < ChatMessageLimits.assistant;
  }

  bool get canImpersonate => canSend && character != null;
  ChatFailureKind? get failure => currentSession?.failure;
  ChatTurn? get retryableTurn {
    final turns = currentSession?.turns;
    if (turns == null || turns.isEmpty) return null;
    final last = turns.last;
    if (!last.userVisibility.includedInHistory ||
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
    if (_cancelMemorySummary() || pluginStopped) _notify();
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
    }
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
      _memory != null && isSettingsCurrent(token) && canChangeModel;

  MemorySummaryOperation? startMemorySummary(ChatSessionSettingsToken token) {
    if (_memorySummary != null || !canGenerateMemorySummary(token)) return null;
    final memory = _memory!;
    final session = currentSession!;
    final revision = session.revision;
    final attempt = ChatMemorySummary(session);
    bool current() =>
        identical(_memorySummary?.attempt, attempt) &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        session.revision == revision &&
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

  bool _cancelMemorySummary() {
    final summary = _memorySummary;
    if (summary == null) return false;
    _memorySummary = null;
    summary.attempt.cancel();
    return true;
  }

  bool get canPreviewPrompt =>
      canChangeModel && !personasUnavailable && draft.trim().isNotEmpty;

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

  Future<ChatPromptPreview?> previewCurrentRequest(
    ChatPromptPreviewRequest request,
  ) async {
    if (!isPromptPreviewCurrent(request)) return null;
    final session = request.session;
    final attempt = ChatGenerationAttempt(
      session: session,
      text: request.previous?.userText ?? session.draft.trim(),
      retryId: request.previous?.id,
      mode: request.previous == null
          ? ChatGenerationMode.send
          : ChatGenerationMode.retry,
    );
    final inputs = await _loadPromptInputs(session, attempt, dryRun: request.dryRun);
    if (!isPromptPreviewCurrent(request)) return null;
    final compiled = await _compileResources(
      session,
      attempt,
      request.previous,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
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
    final assembled = assembleBudgetedChatTurnRequest(
      session: session,
      compiled: compiled,
      dryRun: request.dryRun,
      promptVariables: inputs.variables,
      memoryNote: inputs.memoryNote,
          extraSystemText: inputs.tables.systemText,
          extraNotes: inputs.tables.depthNotes,
      modelContextTokens: modelContextTokens,
      sampling: previewSampling,
      defaultReplyTokens: _defaultMaxTokens,
      maxRequestBytes: _maxRequestBytes,
      throwOnExceeded: false,
    );
    final result = ChatPromptPreview.fromMessages(
      assembled.messages,
      isRetry: request.previous != null,
      assembled: assembled,
    );
    return isPromptPreviewCurrent(request) ? result : null;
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

  ChatCompatibilityVariables? readCompatibilityVariables(ChatSession session, Set<String> keys) {
    if (!identical(currentSession, session) || captureSettings() == null) return null;
    return _variableView(session).compatibility(keys);
  }

  Future<void> refreshActiveVariables() async {
    final token = captureSettings();
    final session = currentSession;
    if (token == null || session == null) return;
    final read = ++_variableRead;
    final shared = await _variableReader.load(session.character);
    if (read != _variableRead || !identical(currentSession, session) ||
        !isSettingsCurrent(token)) {
      return;
    }
    _sharedVariables = shared;
    _notify();
  }

  Future<({ChatPromptVariables variables, DepthNote? memoryNote,
      TablePromptContribution tables})> _loadPromptInputs(
    ChatSession session,
    ChatGenerationAttempt attempt, {
    ChatPromptDryRun? dryRun,
  }) async {
    final memory = loadChatMemoryNote(_memory, session.id);
    final shared = await _variableReader.load(session.character);
    final note = await memory;
    final tables = const TablePromptFormatter().format(
      await _tables?.listTables(session.id) ?? const [],
    );
    final snapshot = ChatVariableView(session, shared).snapshot(
      beforeTurnId: attempt.isContinuation ? null : attempt.retryId,
    );
    return (
      variables: ChatPromptVariables(
        snapshot: snapshot,
        sessionId: session.id,
        characterId: session.character.id,
        context: dryRun?.macros ?? session.macros,
      ),
      memoryNote: note,
      tables: tables,
    );
  }

  void _notify() {
    if (_disposed) return;
    final summary = _memorySummary;
    if (summary != null && !summary.isCurrent()) _cancelMemorySummary();
    final plugin = _pluginGeneration;
    if (plugin != null && !plugin.isCurrent(plugin.scope)) _cancelPluginGeneration();
    final session = currentSession;
    if (_tableSessionId != session?.id) {
      _tableSessionId = session?.id;
      unawaited(_tableChanges?.cancel());
      _tableChanges = session == null ? null : _tables?.watchChanges(session.id).listen((_) {
        if (_disposed || sessionId != session.id) return;
        _previewEpoch++;
        _notify();
      });
    }
    if (!identical(session, _variableSession)) {
      _variableSession = session;
      _sharedVariables = (global: null, character: null);
      _variableRead++;
      if (session != null) unawaited(refreshActiveVariables());
    }
    notifyListeners();
  }

  void setDraft(String value) {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !_catalog.ready ||
        value == draft ||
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
    _notify();
  }

  Future<void> selectCharacter(CharacterCard character) async {
    final request = ++_selectionEpoch;
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    characterSelectionError = null;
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

  bool canForkMessage(ChatMessageTarget target) =>
      target.part == ChatMessagePart.assistant &&
      target.turn != null &&
      identical(target.turn, currentSession?.turns.lastOrNull) &&
      isMessageCurrent(target) &&
      canForkTail(currentSession!.snapshot(), target.turn!.id);

  Future<bool> forkMessage(ChatMessageTarget target) async {
    if (!canForkMessage(target)) return false;
    final source = currentSession!.snapshot();
    final fork = forkChatSession(
      source,
      turnId: target.turn!.id,
      nextId: _catalog.nextId,
      now: DateTime.now().toUtc(),
    );
    if (fork == null) return false;
    return _acceptNewSession(
      target.session,
      fork,
      expectedRevision: source.revision,
      useLatestCharacter: false,
    );
  }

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
    await _admitNewSession(selected, request, consumeUnselectedDraft: true);
  }

  Future<void> _admitNewSession(
    CharacterCard selected,
    int request, {
    required bool consumeUnselectedDraft,
  }) async {
    bool current() =>
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        _catalog.ready &&
        request == _selectionEpoch;
    void create(CharacterCard latest) {
      if (!current() || latest.id != selected.id) return;
      _startNewSession(latest, consumeUnselectedDraft: consumeUnselectedDraft);
    }

    if (!selected.isLibraryManaged) {
      create(selected);
      return;
    }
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

  void _startNewSession(
    CharacterCard selected, {
    required bool consumeUnselectedDraft,
  }) {
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    _settingsEpoch++;
    final previous = currentSession;
    _stop(notify: false);
    if (previous != null) unawaited(_saveStable(previous));
    final next = _catalog.create(selected);
    _personas.apply([next]);
    if (consumeUnselectedDraft) _transferDraft(next, true);
    unawaited(_trackWrite(_persistence.save(next)));
    _notify();
  }

  void _transferDraft(ChatSession session, bool wasUnselected) {
    if (!wasUnselected || _unselectedDraft.isEmpty) return;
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
    if (!canSend || text.trim().isEmpty) return false;
    final session = currentSession!;
    final retry = retryableTurn;
    if (retry != null &&
        session.restoredTurnId == retry.id &&
        text.trim() == retry.userText.trim()) {
      return retryLast();
    }
    return _start(session, text.trim(), null);
  }

  bool sendWithCurrentResources() {
    if (!canSend) return false;
    final text = draft.trim().isNotEmpty
        ? draft.trim()
        : retryableTurn?.userText;
    if (text == null || text.isEmpty) return false;
    return _start(currentSession!, text, null);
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
    if (!canSend || current == null || current.turns.isEmpty) {
      return false;
    }
    final turn = current.turns.last;
    return turn.userVisibility.includedInHistory &&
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
    if (!canSend ||
        !canChangeModel ||
        current == null ||
        current.turns.isEmpty) {
      return false;
    }
    final turn = current.turns.last;
    return turn.id == turnId &&
        turn.replies.length > 1 &&
        turn.assistantVisibility != ChatMessageVisibility.deleted &&
        turn.status != ChatTurnStatus.generating;
  }

  bool selectReply(String turnId, int index) {
    if (!canSelectReply(turnId)) {
      return false;
    }
    final session = currentSession!;
    final previous = session.turns.last;
    if (index < 0 ||
        index >= previous.replies.length ||
        index == previous.selectedReply) {
      return false;
    }
    final selected = previous.selectReply(index);
    session.turns[session.turns.length - 1] = selected;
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
    session.replaceMessageStream(session.messageStream.removeSelectedReply(target.turn!.id));
    session.failure = session.turns.last.failure;
    _changed(session, immediate: true);
    _notify();
    return true;
  }

  bool _start(
    ChatSession session,
    String text,
    ChatTurn? target, {
    ChatGenerationMode mode = ChatGenerationMode.send,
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

  Future<void> _loadAndGenerate(
    ChatGenerationAttempt attempt,
    ChatTurn? previous,
  ) async {
    try {
      // A stopped pending save still owns its tentative routing allocation.
      final earlierSave = _acceptanceSaves[attempt.session.id];
      if (earlierSave != null) await earlierSave;
      if (!_current(attempt)) return;
      if (previous != null && !identical(attempt.session.turns.lastOrNull, previous)) {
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
      );
      if (allocation == null) {
        _fail(attempt, ChatFailureKind.notConfigured, ChatTurnStatus.failed);
        return;
      }
      final inputs = await _loadPromptInputs(session, attempt);
      if (!_current(attempt)) return;
      final compiled = await _compileResources(
        session, attempt, previous, promptVariables: inputs.variables,
      );
      if (!_current(attempt)) return;
      if (attempt.isImpersonation) {
        attempt.plan = allocation.plan;
        attempt.turnId = _catalog.nextId('draft');
        attempt.rules = compiled.rules;
        attempt.sampling = session.samplingOverrides.apply(
          _resolveSampling(compiled.preset?.sampling),
        );
        attempt.messages = assembleChatTurnRequest(
          session: session,
          compiled: compiled,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          extraSystemText: inputs.tables.systemText,
          extraNotes: inputs.tables.depthNotes,
          modelContextTokens: configuration.contextTokens,
          sampling: attempt.sampling,
          defaultReplyTokens: _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
        );
        await _runner.run(
          attempt: attempt,
          isCurrent: () => _current(attempt),
          onDelta: _notify,
          onReasoningDelta: _notify,
          onCandidateDelta: (candidate) {
            if (!_current(attempt)) return;
            session.draft = candidate;
            session.draftRevision++;
            session.restoredTurnId = null;
            _changed(session);
            _notify();
          },
          onComplete: () {
            if (_current(attempt)) {
              _attempt = null;
              _notify();
            }
          },
          onFailure: (kind, status) {
            if (_current(attempt)) {
              _fail(attempt, kind, status);
            }
          },
          rewriteReply: attempt.rules.isEmpty
              ? null
              : (text) =>
                    _planner.reply(text, attempt.rules, macros: session.macros),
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
      final ChatTurn pending;
      if (previous == null) {
        pending = ChatTurn.withReplies(
          id: id,
          userText: compiled.userText,
          replies: [reply],
        );
      } else if (attempt.isRegeneration && previous.assistantText.isNotEmpty) {
        pending = previous.appendReply(reply);
      } else {
        pending = previous.replaceReply(reply);
      }
      if (attempt.previousTurn == null) {
        session.turns.add(pending);
      } else {
        attempt.replace((_) => pending);
      }
      // Resources read the conversation alone; the prompts around it are
      // laid out only now, by the preset in effect, with token/byte budget pruning.
      try {
        attempt.messages = assembleChatTurnRequest(
          session: session,
          compiled: compiled,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          extraSystemText: inputs.tables.systemText,
          extraNotes: inputs.tables.depthNotes,
          modelContextTokens: configuration.contextTokens,
          sampling: sampling,
          defaultReplyTokens: _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
          trailing: attempt.isContinuation ? [
            const ChatMessage(
              role: ChatMessageRole.system,
              content: 'Continue the assistant reply from the unfinished prefix. Add only its continuation.',
            ),
            ChatMessage(
              role: ChatMessageRole.assistant,
              content: attempt.continuationPrefix,
            ),
          ] : const [],
        );
      } on ChatRequestBudgetExceeded {
        if (attempt.previousTurn == null) {
          session.turns.removeWhere((t) => t.id == id);
        } else {
          attempt.replace((_) => attempt.previousTurn!);
        }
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
      if (!attempt.isRegeneration && !attempt.isContinuation) {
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
      await _runner.run(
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
    } catch (_) {
      if (_current(attempt)) {
        _fail(attempt, ChatFailureKind.connectionLoad, ChatTurnStatus.failed);
      }
    }
  }

  Future<KernelGenerationInput> _preparePluginGeneration(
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
          session.modelTarget ?? configuration.currentTarget,
        ),
        cursors: session.routingCursors,
      );
      if (allocation == null) throw const ChatFailure(ChatFailureKind.notConfigured);
      if (raw != null) {
        // 显式顺序不读取角色提示词、历史、记忆或世界书。路由始终由宿主选择。
        final sampling = session.samplingOverrides.apply(_resolveSampling(null));
        final budget = ChatRequestBudget(
          contextTokens: configuration.contextTokens,
          replyTokens: sampling.omitMaxTokens ? 0 : sampling.maxTokens ?? _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
        );
        final tokens = budget.promptTokens;
        final bytes = budget.maxRequestBytes;
        if ((tokens != null && estimateRequestTokens(raw.map((m) => m.content)) > tokens) ||
            (bytes != null && estimateChatRequestBytes(raw) > bytes)) {
          throw const ChatFailure(ChatFailureKind.requestTooLarge);
        }
        return KernelGenerationInput(
          revision: revision, plan: allocation.plan, messages: const [], sampling: sampling,
        );
      }
      final personasRead = await _personas.refresh();
      checkCurrent();
      if (!personasRead) throw const ChatFailure(ChatFailureKind.personaUnavailable);
      final snapshot = ChatSession.fromSnapshot(session.snapshot());
      _personas.apply([snapshot]);
      final attempt = ChatGenerationAttempt(session: snapshot, text: input, retryId: null);
      final inputs = await _loadPromptInputs(snapshot, attempt);
      checkCurrent();
      final compiled = await _compileResources(
        snapshot, attempt, null,
        promptVariables: inputs.variables,
        includeUserInput: input.isNotEmpty,
      );
      checkCurrent();
      final sampling = snapshot.samplingOverrides.apply(_resolveSampling(compiled.preset?.sampling));
      return KernelGenerationInput(
        revision: revision,
        plan: allocation.plan,
        sampling: sampling,
        messages: assembleChatTurnRequest(
          session: snapshot,
          compiled: compiled,
          promptVariables: inputs.variables,
          memoryNote: inputs.memoryNote,
          extraSystemText: inputs.tables.systemText,
          extraNotes: inputs.tables.depthNotes,
          modelContextTokens: configuration.contextTokens,
          sampling: sampling,
          defaultReplyTokens: _defaultMaxTokens,
          maxRequestBytes: _maxRequestBytes,
        ),
      );
    } on ChatRequestBudgetExceeded {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    } on ChatResourceCompileException catch (failure) {
      throw ChatFailure(switch (failure.kind) {
        ChatResourceCompileFailureKind.missing => ChatFailureKind.resourcesUnavailable,
        ChatResourceCompileFailureKind.changed => ChatFailureKind.resourcesChanged,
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
    final messages = includeUserInput ? history : history.sublist(0, history.length - 1);
    final messageCount = session.worldbookMessageCountFor(messageBoundary) -
        (includeUserInput ? 0 : 1);
    var seed = messageCount;
    for (final unit in session.id.codeUnits) {
      seed = (seed * 31 + unit) & 0x7fffffff;
    }
    final selection = session.resources;
    final pins = (attempt.isRetry || attempt.isContinuation)
        ? previous?.resourcePins ?? const []
        : null;
    if (pins != null && pins.isEmpty) return ChatTurnPlan.plain(messages);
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
        return ChatTurnPlan.plain(messages);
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
        characterId: session.character.id,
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
    return _planner.plan(
      catalog: catalog,
      selection: selection,
      messages: messages,
      retryPins: pins,
      generationMode: attempt.promptMode,
      rewriteUserMessage: attempt.mode == ChatGenerationMode.send,
      hasCurrentUserMessage: includeUserInput,
      character: session.character,
      timing: attempt.isContinuation
          ? session.worldbookTiming?.forTurn(null) ??
                const WorldbookTimingState.empty()
          : session.worldbookTiming?.forTurn(attempt.retryId) ??
                const WorldbookTimingState.empty(),
      messageCount: messageCount,
      worldbookSettings: session.worldbookSettings.effective,
      random: dryRun?.worldbookRandom ?? Random(seed),
      macros: dryRun?.macros ?? session.macros,
      promptVariables: promptVariables,
    );
  }

  void _saveBlocked(ChatGenerationAttempt attempt) {
    final session = attempt.session;
    attempt.rollbackAllocation();
    if (attempt.previousTurn == null) {
      final index = session.turns.indexWhere(
        (turn) => turn.id == attempt.turnId,
      );
      if (index >= 0) session.turns.removeAt(index);
    } else {
      attempt.replace((_) => attempt.previousTurn!);
    }
    if (!attempt.isRegeneration &&
        attempt.turnId != null &&
        session.restoredTurnId == attempt.turnId) {
      session.restoredTurnId =
          attempt.previousRestoredTurnId != null &&
              session.turns.any(
                (turn) => turn.id == attempt.previousRestoredTurnId,
              )
          ? attempt.previousRestoredTurnId
          : null;
    }
    attempt.restoreDraft();
    if (!attempt.isRegeneration &&
        session.restoredTurnId != null &&
        !session.turns.any((turn) => turn.id == session.restoredTurnId)) {
      session.restoredTurnId = null;
    }
    session.changed(DateTime.now().toUtc());
    if (identical(_attempt, attempt)) _attempt = null;
    _notify(); // Explicit retry-save only; never auto-generates or retries IO.
  }

  void _fail(
    ChatGenerationAttempt attempt,
    ChatFailureKind kind,
    ChatTurnStatus status,
  ) {
    if (!_current(attempt)) return;
    if (attempt.isImpersonation) {
      _attempt = null;
      _notify();
      return;
    }
    attempt.session.failure = kind;
    attempt.replace(
      (turn) => turn.withReply(
        text: turn.assistantText,
        status: status,
        failure: kind,
      ),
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
    _completedReplyTurnIdBySession[session.id] = completedTurn.id;
    _completedReplySerialBySession.update(
      session.id,
      (serial) => serial + 1,
      ifAbsent: () => 1,
    );
    // The app restored this draft for a reply that is now regenerated. Text
    // typed since then has already dropped the marker and stays untouched.
    if (attempt.isRegeneration && session.restoredTurnId == attempt.turnId) {
      session.draft = '';
      session.draftRevision++;
      session.restoredTurnId = null;
    }
    _finish(attempt);
  }

  void _finish(ChatGenerationAttempt attempt) {
    if (!_current(attempt)) return;
    attempt.discardEmptyRegeneration();
    _attempt = null;
    attempt.operation?.cancel();
    _changed(attempt.session, immediate: true);
    _notify();
  }

  void stop() => _stop(notify: true, persist: !_writesFrozen);

  void _stop({required bool notify, bool persist = true}) {
    final stoppedPlugin = _cancelPluginGeneration();
    final attempt = _attempt;
    if (attempt == null) {
      if (stoppedPlugin && notify) _notify();
      return;
    }
    _attempt = null;
    if (attempt.isImpersonation) {
      attempt.operation?.cancel();
      if (notify) _notify();
      return;
    }
    attempt.replace(
      (turn) => turn
          .withReply(text: turn.assistantText, status: ChatTurnStatus.stopped)
          .withRouting(turn.routing?.stopPending()),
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

  Future<bool> _flush({
    bool forBackup = false,
    bool forRuntimeSwitch = false,
  }) async {
    bool blocked() =>
        _retiredAfterRestore ||
        (_backupWritesFrozen && !forBackup) ||
        (_runtimeSwitch != null && !forRuntimeSwitch);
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
    await _runtimeSwitch?.future;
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
    _disposeStarted = true;
    _disposed = true;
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
    super.dispose();
  }
}
