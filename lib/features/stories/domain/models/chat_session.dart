// 保存单个对话的设置和草稿，以兼容回合编辑合并独立消息流快照。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';

import '../services/chat_budget_assembler.dart';
import '../services/chat_opening_origin.dart';
import '../services/chat_preset_assembler.dart';
import '../services/chat_prompt_parts.dart';
import '../variables/chat_mvu_state.dart';
import 'chat_appearance_overrides.dart';
import 'chat_auto_summary.dart';
import 'chat_character_overrides.dart';
import 'chat_failure.dart';
import 'chat_message.dart';
import 'chat_message_record.dart';
import 'chat_message_stream.dart';
import 'chat_message_stream_writes.dart';
import 'chat_message_visibility.dart';
import 'chat_plugin_grant.dart';
import 'chat_reply.dart';
import 'chat_request_budget.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_sampling_overrides.dart';
import 'chat_session_failure.dart';
import 'chat_session_note.dart';
import 'chat_session_snapshot.dart';
import 'chat_turn.dart';
import 'chat_worldbook_settings.dart';

final class ChatSession {
  ChatSession(
    this.character, {
    required this.id,
    required DateTime now,
    this.modelTarget,
    this.personaId,
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
    this.worldbookSettings = const ChatWorldbookSettings.defaults(),
  }) : opening = character.openingMessage,
       createdAt = now,
       updatedAt = now;

  ChatSession.fromSnapshot(ChatSessionSnapshot snapshot)
    : id = snapshot.id,
      character = snapshot.character,
      opening = snapshot.opening,
      openingVisibility = snapshot.openingVisibility,
      createdAt = snapshot.createdAt,
      updatedAt = snapshot.updatedAt,
      customTitle = snapshot.customTitle,
      sessionNote = snapshot.sessionNote,
      characterOverrides = snapshot.characterOverrides,
      samplingOverrides = snapshot.samplingOverrides,
      autoSummary = snapshot.autoSummary,
      modelTarget = snapshot.modelTarget,
      personaId = snapshot.personaId,
      appearanceOverrides = snapshot.appearanceOverrides,
      resources = snapshot.resources,
      worldbookTiming = snapshot.worldbookTiming,
      worldbookSettings = snapshot.worldbookSettings,
      pluginGrants = snapshot.pluginGrants,
      pluginGenerationMode = snapshot.pluginGenerationMode,
      revision = snapshot.revision + (snapshot.wasInterrupted ? 1 : 0),
      savedRevision = snapshot.revision,
      draft = snapshot.draft,
      restoredTurnId = snapshot.restoredTurnId,
      failure = snapshot.failure {
    _messageStream = snapshot.messageStream;
    _variableBase = _messageStream!.chatVariables;
    _turns = _messageStream!.projectTurns();
    _entries = _messageStream!.projectEntries();
    routingCursors = snapshot.routingCursors;
  }

  final String id;
  final CharacterCard character;

  /// The greeting as stored: the card's text with its macros left in place.
  String opening;
  ChatMessageVisibility openingVisibility = ChatMessageVisibility.visible;
  final DateTime createdAt;
  DateTime updatedAt;
  ModelTarget? modelTarget;

  /// This conversation's own persona choice; null follows the default.
  String? personaId;

  /// Who the user currently is here. Set by the owner from [personaId] and
  /// the persona library, and never stored with the conversation.
  Persona? persona;
  ChatAppearanceOverrides? appearanceOverrides;
  ChatResourceSelection resources;
  WorldbookTimingCheckpoint? worldbookTiming;
  ChatWorldbookSettings worldbookSettings;
  List<ChatPluginGrant> pluginGrants = const [];
  PluginGenerationMode pluginGenerationMode =
      PluginGenerationMode.confirmEachCall;
  /// 由 [messageStream] 派生的只读投影；写入一律经消息流按消息与候选身份进行。
  List<ChatTurn> _turns = const [];
  List<ChatTurn> get turns => _turns;

  /// Canonical rows in stored order, each annotated with its turn when linked.
  /// Unlike [turns], narrator/system rows and script-inserted messages are kept.
  List<ChatMessageStreamEntry> _entries = const [];
  List<ChatMessageStreamEntry> get entries => _entries;
  ChatMessageStream? _messageStream;
  Map<String, Object?> _variableBase = const {};
  final _mvu = ChatMvuState();

  Map<String, Object?> get detachedCharacterVariables =>
      _messageStream?.characterVariables ?? const {};

  /// Retry/regenerate read the state before their target; a continuation
  /// reads the approved part of the selected reply it is extending.
  Map<String, Object?> projectedChatVariables({String? beforeTurnId}) {
    final boundary = beforeTurnId == null
        ? -1
        : turns.indexWhere((turn) => turn.id == beforeTurnId);
    return _mvu.project(
      base: _variableBase,
      turns: turns,
      endBefore: boundary < 0 ? null : boundary,
    );
  }

  /// 把本次成功生成的片段和正文放进同一文档；保留旧授权，不跨越中断或导入的前缀。
  void releaseReplyVariables(ChatTurn completed, {required String prefix}) {
    if (turns.isEmpty ||
        turns.last.id != completed.id ||
        turns.last.selectedReply != completed.selectedReply ||
        completed.status != ChatTurnStatus.complete) {
      return;
    }
    final selected = completed.replies[completed.selectedReply];
    final ranges = selected.mvuRanges;
    final start = prefix.length;
    final end = selected.text.length;
    if (start >= end ||
        !selected.text.startsWith(prefix) ||
        ranges.length >= ChatReply.maxMvuRanges ||
        (ranges.isNotEmpty && ranges.last.end > start)) {
      return;
    }
    final range = (start: start, end: end);
    if (!ChatMvuState.acceptsRelease(
      variables: projectedChatVariables(),
      turn: completed,
      range: range,
    )) {
      return;
    }
    replaceMessageStream(messageStream.withCandidate(
      completed.id,
      completed.assistantCandidateIds[completed.selectedReply],
      (reply) => reply.withMvuRanges([...ranges, range]),
    ));
  }

  /// 唯一消息流真相：无 stream 时从只读 turns 投影构造，绝不双向缝合。
  ChatMessageStream get messageStream {
    final stored = _messageStream;
    if (stored == null) {
      return _messageStream = ChatMessageStream.fromTurns(
        opening: opening,
        openingVisibility: openingVisibility,
        turns: turns,
        characterName: character.name,
        createdAt: createdAt,
      );
    }
    // 旧 UI 合同直接改 opening/openingVisibility；同步进已物化 stream 的开场记录。
    final openingRecord = stored.opening;
    final isDeleted = openingVisibility == ChatMessageVisibility.deleted;
    final isHidden = !openingVisibility.includedInHistory;
    final targetMes = isDeleted ? '' : opening;
    if (openingRecord == null) {
      if (opening.isEmpty && openingVisibility == ChatMessageVisibility.visible) {
        return stored;
      }
      final record = ChatMessageRecord(
        id: 'msg-opening',
        role: ChatMessageRole.assistant,
        name: character.name,
        hidden: isHidden,
        mes: targetMes,
        createdAt: createdAt,
      );
      return _messageStream = stored.copyWith(
        messages: [record, ...stored.messages],
        openingMessageId: record.id,
        openingVisibility: openingVisibility,
      );
    }
    final becameDeleted =
        isDeleted && stored.openingVisibility != ChatMessageVisibility.deleted;
    final needsOpeningSync =
        stored.openingVisibility != openingVisibility ||
        openingRecord.hidden != isHidden ||
        openingRecord.mes != targetMes;
    if (!needsOpeningSync) return stored;
    return _messageStream = stored.copyWith(
      openingVisibility: openingVisibility,
      messages: [
        for (final record in stored.messages)
          record.id == stored.openingMessageId
              ? record.withLegacyText(
                  targetMes,
                  hidden: isHidden,
                  deleted: becameDeleted || isDeleted,
                )
              : record,
      ],
    );
  }

  /// Replaces canonical messages and refreshes the compatibility projection.
  /// The caller owns revision/save scheduling, as with edits to [turns].
  void replaceMessageStream(ChatMessageStream stream) {
    if (!identical(_messageStream?.chatVariables, stream.chatVariables)) {
      _variableBase = stream.chatVariables;
    }
    _messageStream = stream;
    opening = stream.opening?.mes ?? '';
    openingVisibility = stream.openingVisibility;
    _turns = stream.projectTurns();
    _entries = stream.projectEntries();
    _openingText = null;
  }

  /// 旧整回合编辑适配器，仅供尚未迁移的调用者；产品写入使用
  /// [ChatMessageStreamWrites] 按 messageId/candidateId 改写消息流。
  void updateTurn(String turnId, ChatTurn Function(ChatTurn) mutation) {
    final stream = messageStream;
    final index = stream.turnLinks.indexWhere((link) => link.state.id == turnId);
    if (index == -1) return;

    final link = stream.turnLinks[index];
    // 传入完整投影（含正文），而非 link.state 里被剥空文本的骨架。
    final currentTurn = turns[index];
    final updatedTurn = mutation(currentTurn);

    final eraseUser =
        updatedTurn.userVisibility == ChatMessageVisibility.deleted &&
        link.state.userVisibility != ChatMessageVisibility.deleted;
    final eraseAssistant =
        updatedTurn.assistantVisibility == ChatMessageVisibility.deleted &&
        link.state.assistantVisibility != ChatMessageVisibility.deleted;

    final userHidden = !updatedTurn.userVisibility.includedInHistory;
    final assistantHidden = !updatedTurn.assistantVisibility.includedInHistory;
    final userText = eraseUser ? '' : updatedTurn.userText;
    final swipes = eraseAssistant
        ? const ['']
        : [for (final reply in updatedTurn.replies) reply.text];
    final swipeId = eraseAssistant ? 0 : updatedTurn.selectedReply;
    final assistantRecord =
        stream.messageAt(stream.indexOfId(link.assistantMessageId))!;
    final List<String> candidateIds;
    if (eraseAssistant) {
      candidateIds = [
        updatedTurn.hasExplicitAssistantCandidateIds
            ? updatedTurn.assistantCandidateIds[updatedTurn.selectedReply]
            : assistantRecord.candidateIds[assistantRecord.swipeId],
      ];
    } else if (updatedTurn.hasExplicitAssistantCandidateIds) {
      candidateIds = updatedTurn.assistantCandidateIds;
    } else if (updatedTurn.replies.length == assistantRecord.swipes.length) {
      candidateIds = assistantRecord.candidateIds;
    } else if (updatedTurn.replies.length == 1) {
      candidateIds = [assistantRecord.candidateIds[assistantRecord.swipeId]];
    } else {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }

    final messages = <ChatMessageRecord>[
      for (final record in stream.messages)
        if (record.id == link.userMessageId)
          record.withLegacyText(
            userText,
            hidden: userHidden,
            deleted: eraseUser,
          )
        else if (record.id == link.assistantMessageId)
          ChatMessageRecord(
            id: record.id,
            role: record.role,
            name: record.name,
            hidden: assistantHidden,
            mes: swipes[swipeId],
            createdAt: record.createdAt,
            swipes: swipes,
            candidateIds: candidateIds,
            swipeId: swipeId,
            variables: eraseAssistant
                ? const []
                : [for (final id in candidateIds)
                    record.candidateIds.contains(id)
                        ? record.variables[record.candidateIds.indexOf(id)]
                        : const <String, Object?>{}],
            swipeInfo: eraseAssistant
                ? const []
                : [for (final id in candidateIds)
                    record.candidateIds.contains(id)
                        ? record.swipeInfo[record.candidateIds.indexOf(id)]
                        : const <String, Object?>{}],
            extra: record.extra,
          )
        else
          record,
    ];
    final currentLinks = List<ChatTurnLink>.of(stream.turnLinks);
    currentLinks[index] = ChatTurnLink(
      state: updatedTurn,
      userMessageId: link.userMessageId,
      assistantMessageId: link.assistantMessageId,
    );
    replaceMessageStream(stream.copyWith(
      messages: messages,
      turnLinks: currentLinks,
    ));
  }

  /// 追加待定回合，可复用已有用户楼，或只追加助手楼，不合成用户消息。
  void appendTurn(
    ChatTurn turn, {
    ChatMessageRecord? existingUser,
    bool assistantOnly = false,
  }) {
    final stream = messageStream;
    if (assistantOnly && (existingUser != null || turn.userText.isNotEmpty ||
        turn.userVisibility != ChatMessageVisibility.deleted)) {
      throw StateError('invalid');
    }
    if (existingUser != null &&
        (existingUser.role != ChatMessageRole.user ||
            existingUser.hidden ||
            turn.userText != existingUser.mes ||
            !identical(
              stream.messageAt(stream.indexOfId(existingUser.id)),
              existingUser,
            ))) {
      throw StateError('stale');
    }
    final fresh = ChatMessageStream.fromTurns(
      opening: '',
      openingVisibility: stream.openingVisibility,
      turns: [turn],
      characterName: character.name,
      createdAt: createdAt,
    );
    final link = fresh.turnLinks.single;
    replaceMessageStream(stream.copyWith(
      messages: [
        ...stream.messages,
        for (final message in fresh.messages)
          if (message.id != fresh.openingMessageId &&
              ((!assistantOnly && existingUser == null) ||
                  message.id != link.userMessageId))
            message,
      ],
      turnLinks: [
        ...stream.turnLinks,
        if (!assistantOnly && existingUser == null)
          link
        else
          ChatTurnLink(
            state: turn,
            userMessageId: existingUser?.id,
            assistantMessageId: link.assistantMessageId,
          ),
      ],
    ));
  }

  void removeTurn(String turnId, {bool keepUserMessage = false}) {
    final stream = messageStream;
    final link = stream.turnLinks
        .firstWhere((item) => item.state.id == turnId, orElse: () => throw StateError('stale'));
    final messages = [
      for (final message in stream.messages)
        if (message.id != link.assistantMessageId &&
            (keepUserMessage || message.id != link.userMessageId))
          message,
    ];
    replaceMessageStream(stream.copyWith(
      messages: messages,
      turnLinks: [
        for (final item in stream.turnLinks)
          if (item.state.id != turnId) item,
      ],
    ));
  }

  /// 通过唯一的 stream 写入口追加多个回合；调用方仍拥有修订与保存调度。
  void appendTurns(Iterable<ChatTurn> added) {
    var stream = messageStream;
    for (final turn in added) {
      final fresh = ChatMessageStream.fromTurns(
        opening: '',
        openingVisibility: stream.openingVisibility,
        turns: [turn],
        characterName: character.name,
        createdAt: createdAt,
      );
      final appended = fresh.messages
          .where((message) => message.id != fresh.openingMessageId)
          .toList();
      stream = stream.copyWith(
        messages: [...stream.messages, ...appended],
        turnLinks: [...stream.turnLinks, ...fresh.turnLinks],
      );
    }
    replaceMessageStream(stream);
  }

  void insertTurn(int index, ChatTurn turn) {
    final stream = messageStream;
    final fresh = ChatMessageStream.fromTurns(
      opening: '',
      openingVisibility: stream.openingVisibility,
      turns: [turn],
      characterName: character.name,
      createdAt: createdAt,
    );
    final inserted = fresh.messages
        .where((message) => message.id != fresh.openingMessageId)
        .toList();
    // 计算插入点：第 index 个 link 的 user 记录之前；越界时追加尾部。
    final linkCount = stream.turnLinks.length;
    final anchor = index < linkCount
        ? stream.indexOfId(stream.turnLinks[index].firstMessageId)
        : stream.messages.length;
    final safeAnchor = anchor < 0 ? stream.messages.length : anchor;
    // 插入点按 user 记录位置：新 link 落在锚点之前的链接之后；越界时追加尾部。
    final links = <ChatTurnLink>[];
    var insertedDone = false;
    for (final link in stream.turnLinks) {
      if (!insertedDone &&
          stream.indexOfId(link.firstMessageId) >= safeAnchor) {
        links.addAll(fresh.turnLinks);
        insertedDone = true;
      }
      links.add(link);
    }
    if (!insertedDone) links.addAll(fresh.turnLinks);
    replaceMessageStream(stream.copyWith(
      messages: [
        ...stream.messages.take(safeAnchor),
        ...inserted,
        ...stream.messages.skip(safeAnchor),
      ],
      turnLinks: links,
    ));
  }

  List<ChatRoutingCursor> routingCursors = const [];
  String draft = '';
  int draftRevision = 0;
  ChatFailureKind? failure;
  String? restoredTurnId;
  int revision = 1;
  int savedRevision = 0;
  bool saveFailed = false;
  bool saving = false;

  String? _openingText;
  String? _openingSource;
  Persona? _openingPersona;

  List<String> get openingChoices => List.unmodifiable([
    character.openingMessage,
    ...character.alternateGreetings,
  ]);

  int get openingIndex =>
      ChatOpeningOrigin.resolve(_messageStream, character)?.swipeId ??
      openingChoices.indexOf(opening);

  String previewOpening(int index) => _expandOpening(
    ChatOpeningOrigin.resolve(_messageStream, character)?.swipes[index] ??
        openingChoices[index],
  );

  bool selectOpening(int index) {
    final choices = openingChoices;
    if (openingVisibility == ChatMessageVisibility.deleted ||
        turns.isNotEmpty ||
        index < 0 ||
        index >= choices.length) {
      return false;
    }
    final prepared = ChatOpeningOrigin.resolve(messageStream, character);
    if (prepared != null) {
      if (prepared.swipeId == index) return true;
      final selected = prepared.selectSwipe(index)!;
      replaceMessageStream(_messageStream!.copyWith(messages: [
        for (final record in _messageStream!.messages)
          record.id == selected.id ? selected : record,
      ]));
      return true;
    }
    if (opening == choices[index]) {
      return true;
    }
    opening = choices[index];
    _openingText = null;
    return true;
  }

  String _expandOpening(
    String text, {
    MacroVariableResolver? variables,
    Map<String, Object?>? templateVariables,
  }) => expandMacros(
    text,
    _macros(
      now: createdAt.toLocal,
      repeatable: true,
      includeOverrides: false,
    ).withValues({MacroValue.greeting: text}),
    variables: variables,
    templateVariables: templateVariables,
  );

  /// The greeting as shown and sent. Its time and random macros are tied to
  /// this conversation, so every rebuild and request reads the same text; only
  /// a change of [persona] or [opening] rewrites it.
  String get openingText {
    if (openingVisibility == ChatMessageVisibility.deleted) {
      return '';
    }
    final shown = _openingText;
    if (shown != null &&
        _openingPersona == persona &&
        _openingSource == opening) {
      return shown;
    }
    _openingSource = opening;
    _openingPersona = persona;
    return _openingText = _expandOpening(opening);
  }

  /// What macros in this conversation's prompts and resources resolve to.
  MacroContext get macros => _macros();

  MacroContext _macros({
    DateTime Function() now = DateTime.now,
    bool repeatable = false,
    bool includeOverrides = true,
  }) =>
      characterMacros(
        character,
        userName: persona?.name ?? MacroContext.defaultUserName,
        persona: persona?.description ?? '',
        now: now,
        stableSeed: id,
        repeatable: repeatable,
      ).withValues({
        MacroValue.greeting: opening,
        if (includeOverrides) ...{
          MacroValue.description:
              characterOverrides.description ?? character.description,
          MacroValue.personality:
              characterOverrides.personality ?? character.personality,
          MacroValue.scenario:
              characterOverrides.scenario ?? character.scenario,
        },
      });

  static const maxTitleLength = 120;

  static final _invalidTitleCharacters = RegExp(r'[\x00-\x1f\x7f  ]');

  static bool isValidTitle(String value) =>
      value.trim().isNotEmpty &&
      value.length <= maxTitleLength &&
      !_invalidTitleCharacters.hasMatch(value);

  String? customTitle;
  ChatSessionNote sessionNote = const ChatSessionNote();

  /// 本会话的自动摘要间隔与上次自动摘要位置。
  ChatAutoSummary autoSummary = const ChatAutoSummary();
  ChatCharacterOverrides characterOverrides = const ChatCharacterOverrides();
  ChatSamplingOverrides samplingOverrides = const ChatSamplingOverrides.empty();

  String get title {
    if (customTitle != null) {
      return customTitle!;
    }
    for (final turn in turns) {
      if (turn.userVisibility.includedInHistory) {
        return turn.userText;
      }
    }
    return '新对话';
  }

  /// 旧版本或外部来源可能把占位文案写成标题，显示时按未命名处理。
  static const _placeholderTitles = {'新建对话', '新对话'};

  static const _displaySnippetLength = 16;

  /// 列表显示用的派生标题，不写回存储：用户命名优先，否则为
  /// 「角色名 · 首条用户消息前 16 字」，尚无用户消息时只用角色名。
  String get displayTitle {
    final custom = customTitle?.trim();
    if (custom != null &&
        custom.isNotEmpty &&
        !_placeholderTitles.contains(custom)) {
      return custom;
    }
    final name = character.name.trim();
    String? snippet;
    for (final turn in turns) {
      if (!turn.userVisibility.includedInHistory) continue;
      final text = turn.userText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      final runes = text.runes;
      snippet = runes.length <= _displaySnippetLength
          ? text
          : '${String.fromCharCodes(runes.take(_displaySnippetLength)).trimRight()}…';
      break;
    }
    if (snippet == null) return name.isEmpty ? '新对话' : name;
    return name.isEmpty ? snippet : '$name · $snippet';
  }

  String get preview {
    for (final turn in turns.reversed) {
      if (turn.assistantVisibility.includedInHistory &&
          turn.assistantText.isNotEmpty) {
        return turn.assistantText;
      }
      if (turn.userVisibility.includedInHistory) {
        return turn.userText;
      }
    }
    if (draft.isNotEmpty) {
      return draft;
    }
    return openingVisibility.includedInHistory ? openingText : '';
  }

  bool get dirty => revision > savedRevision;

  void changed(DateTime now) {
    revision++;
    // A wall-clock correction must not produce an invalid stored timestamp.
    if (now.isAfter(updatedAt)) {
      updatedAt = now;
    }
  }

  ChatSessionSnapshot snapshot() => ChatSessionSnapshot(
    id: id,
    character: character,
    opening: opening,
    openingVisibility: openingVisibility,
    createdAt: createdAt,
    updatedAt: updatedAt,
    revision: revision,
    customTitle: customTitle,
    sessionNote: sessionNote,
    characterOverrides: characterOverrides,
    samplingOverrides: samplingOverrides,
    autoSummary: autoSummary,
    modelTarget: modelTarget,
    personaId: personaId,
    appearanceOverrides: appearanceOverrides,
    resources: resources,
    worldbookTiming: worldbookTiming,
    worldbookSettings: worldbookSettings,
    pluginGrants: pluginGrants,
    pluginGenerationMode: pluginGenerationMode,
    turns: turns,
    messageStream: messageStream,
    routingCursors: routingCursors,
    draft: draft,
    restoredTurnId: restoredTurnId,
    failure: failure,
  );

  /// The conversation up to and including [pending], as resources read it.
  List<ChatMessage> historyFor(
    ChatTurn pending, {
    MacroVariableResolver? variables,
    Map<String, Object?>? templateVariables,
  }) => buildChatHistory(
    opening: !openingVisibility.includedInHistory
        ? ''
        : variables == null && templateVariables == null
        ? openingText
        : _expandOpening(
            opening,
            variables: variables,
            templateVariables: templateVariables,
          ),
    turns: turns,
    pending: pending,
    messageStream: messageStream,
  );

  /// 按规范历史投影计数，不使用隐藏/删除槽位的物理下标。
  int worldbookMessageCountFor(ChatTurn pending) => historyFor(pending).length;

  /// The whole request around [history], laid out by [preset] or, without
  /// one, by the standard preset. [lore] is activated worldbook text.
  List<ChatMessage> requestFor(
    List<ChatMessage> history, {
    Preset? preset,
    ActivatedLore lore = const ActivatedLore.none(),
    MacroContext? macroContext,
    DepthNote? memoryNote,
    List<DepthNote> extraNotes = const [],
    String? extraSystemText,
    Map<String, Object?>? templateVariables,
    MacroVariableResolver? variables,
  }) => assemblePresetRequest(
    preset: preset ?? standardPreset,
    character: character,
    history: history,
    macros: macroContext ?? macros,
    persona: persona,
    sessionNote: sessionNote,
    characterOverrides: characterOverrides,
    lore: lore,
    memoryNote: memoryNote,
    extraNotes: extraNotes,
    extraSystemText: extraSystemText,
    templateVariables: templateVariables,
    variables: variables,
  );

  /// Assembles [history] under [budget], returning pruning and token metrics.
  ChatAssembledRequest budgetedRequestFor(
    List<ChatMessage> history, {
    required ChatRequestBudget budget,
    Preset? preset,
    ActivatedLore lore = const ActivatedLore.none(),
    MacroContext? macroContext,
    DepthNote? memoryNote,
    List<DepthNote> extraNotes = const [],
    String? extraSystemText,
    Map<String, Object?>? templateVariables,
    MacroVariableResolver? variables,
    List<ChatMessage> trailing = const [],
    bool throwOnExceeded = true,
  }) => assembleBudgetedPresetRequest(
    preset: preset ?? standardPreset,
    character: character,
    history: history,
    budget: budget,
    macros: macroContext ?? macros,
    persona: persona,
    sessionNote: sessionNote,
    characterOverrides: characterOverrides,
    lore: lore,
    memoryNote: memoryNote,
    extraNotes: extraNotes,
    extraSystemText: extraSystemText,
    templateVariables: templateVariables,
    variables: variables,
    trailing: trailing,
    throwOnExceeded: throwOnExceeded,
  );
}
