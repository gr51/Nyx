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

import '../services/chat_budget_assembler.dart';
import '../services/chat_opening_origin.dart';
import '../services/chat_preset_assembler.dart';
import '../services/chat_prompt_parts.dart';
import '../variables/chat_mvu_state.dart';
import 'chat_appearance_overrides.dart';
import 'chat_character_overrides.dart';
import 'chat_failure.dart';
import 'chat_message.dart';
import 'chat_message_visibility.dart';
import 'chat_message_stream.dart';
import 'chat_plugin_grant.dart';
import 'chat_reply.dart';
import 'chat_request_budget.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_sampling_overrides.dart';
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
      modelTarget = snapshot.modelTarget,
      personaId = snapshot.personaId,
      appearanceOverrides = snapshot.appearanceOverrides,
      resources = snapshot.resources,
      worldbookTiming = snapshot.worldbookTiming,
      worldbookSettings = snapshot.worldbookSettings,
      pluginGrants = snapshot.pluginGrants,
      revision = snapshot.revision + (snapshot.wasInterrupted ? 1 : 0),
      savedRevision = snapshot.revision,
      draft = snapshot.draft,
      restoredTurnId = snapshot.restoredTurnId,
      failure = snapshot.failure {
    _messageStream = snapshot.messageStream;
    _variableBase = _messageStream!.chatVariables;
    turns.addAll(snapshot.turns);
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
  final List<ChatTurn> turns = [];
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
    if (!identical(turns.lastOrNull, completed) ||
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
    turns[turns.length - 1] = completed.replaceReply(
      selected.withMvuRanges([...ranges, range]),
    );
  }

  /// The persistent stream, reconciled with edits made through the legacy UI.
  ChatMessageStream get messageStream {
    final previous = _messageStream;
    return _messageStream = previous == null
        ? ChatMessageStream.fromTurns(
            opening: opening,
            openingVisibility: openingVisibility,
            turns: turns,
            characterName: character.name,
            createdAt: createdAt,
          )
        : previous.reconcile(
            opening: opening,
            openingVisibility: openingVisibility,
            turns: turns,
            characterName: character.name,
            createdAt: createdAt,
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
    turns
      ..clear()
      ..addAll(stream.projectTurns());
    _openingText = null;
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
    modelTarget: modelTarget,
    personaId: personaId,
    appearanceOverrides: appearanceOverrides,
    resources: resources,
    worldbookTiming: worldbookTiming,
    worldbookSettings: worldbookSettings,
    pluginGrants: pluginGrants,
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
  );

  /// Stable message slots: opening, two per accepted turn, then pending input.
  /// Hidden/deleted text and an empty failed reply never rewind the clock.
  int worldbookMessageCountFor(ChatTurn pending) {
    var count = 1;
    for (final turn in turns) {
      if (turn.id == pending.id) {
        break;
      }
      count += 2;
    }
    return count + 1;
  }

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
