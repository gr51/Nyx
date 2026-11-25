// 保存单个对话的设置、内存状态和草稿版本，向存储提供独立快照。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

import '../services/chat_context_builder.dart';
import '../services/chat_preset_assembler.dart';
import '../services/chat_prompt_parts.dart';
import 'chat_appearance_overrides.dart';
import 'chat_failure.dart';
import 'chat_message.dart';
import 'chat_plugin_grant.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_session_snapshot.dart';
import 'chat_turn.dart';

final class ChatSession {
  ChatSession(
    this.character, {
    required this.id,
    required DateTime now,
    this.modelTarget,
    this.personaId,
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
  }) : opening = character.openingMessage,
       createdAt = now,
       updatedAt = now;

  ChatSession.fromSnapshot(ChatSessionSnapshot snapshot)
    : id = snapshot.id,
      character = snapshot.character,
      opening = snapshot.opening,
      createdAt = snapshot.createdAt,
      updatedAt = snapshot.updatedAt,
      modelTarget = snapshot.modelTarget,
      personaId = snapshot.personaId,
      appearanceOverrides = snapshot.appearanceOverrides,
      resources = snapshot.resources,
      pluginGrants = snapshot.pluginGrants,
      revision = snapshot.revision + (snapshot.wasInterrupted ? 1 : 0),
      savedRevision = snapshot.revision,
      draft = snapshot.draft,
      restoredTurnId = snapshot.restoredTurnId,
      failure = snapshot.failure {
    turns.addAll(snapshot.turns);
    routingCursors = snapshot.routingCursors;
  }

  final String id;
  final CharacterCard character;

  /// The greeting as stored: the card's text with its macros left in place.
  final String opening;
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
  List<ChatPluginGrant> pluginGrants = const [];
  final List<ChatTurn> turns = [];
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
  Persona? _openingPersona;

  /// The greeting as shown and sent. Its time and random macros are tied to
  /// this conversation, so every rebuild and request reads the same text; only
  /// a change of [persona] rewrites it.
  String get openingText {
    final shown = _openingText;
    if (shown != null && _openingPersona == persona) return shown;
    _openingPersona = persona;
    return _openingText = expandMacros(
      opening,
      _macros(now: createdAt.toLocal, repeatable: true),
    );
  }

  /// What macros in this conversation's prompts and resources resolve to.
  MacroContext get macros => _macros();

  MacroContext _macros({
    DateTime Function() now = DateTime.now,
    bool repeatable = false,
  }) => characterMacros(
    character,
    userName: persona?.name ?? MacroContext.defaultUserName,
    persona: persona?.description ?? '',
    now: now,
    stableSeed: id,
    repeatable: repeatable,
  );

  String get title => turns.isEmpty ? '新对话' : turns.first.userText;
  String get preview {
    if (turns.isEmpty) return draft.isEmpty ? openingText : draft;
    final last = turns.last;
    return last.assistantText.isEmpty ? last.userText : last.assistantText;
  }

  bool get dirty => revision > savedRevision;

  void changed(DateTime now) {
    revision++;
    // A wall-clock correction must not produce an invalid stored timestamp.
    if (now.isAfter(updatedAt)) updatedAt = now;
  }

  ChatSessionSnapshot snapshot() => ChatSessionSnapshot(
    id: id,
    character: character,
    opening: opening,
    createdAt: createdAt,
    updatedAt: updatedAt,
    revision: revision,
    modelTarget: modelTarget,
    personaId: personaId,
    appearanceOverrides: appearanceOverrides,
    resources: resources,
    pluginGrants: pluginGrants,
    turns: turns,
    routingCursors: routingCursors,
    draft: draft,
    restoredTurnId: restoredTurnId,
    failure: failure,
  );

  /// The conversation up to and including [pending], as resources read it.
  List<ChatMessage> historyFor(ChatTurn pending) =>
      buildChatHistory(opening: openingText, turns: turns, pending: pending);

  /// The whole request around [history]. [preset] decides its layout; without
  /// one the built-in layout applies. [lore] is matched worldbook text.
  List<ChatMessage> requestFor(
    List<ChatMessage> history, {
    Preset? preset,
    List<String> lore = const [],
  }) => preset == null
      ? applyPromptInjections(
          character: character,
          messages: buildChatContext(
            character: character,
            history: history,
            macros: macros,
            persona: persona,
            lore: lore,
          ),
          macros: macros,
          persona: persona,
        )
      : assemblePresetRequest(
          preset: preset,
          character: character,
          history: history,
          macros: macros,
          persona: persona,
          lore: lore,
        );
}
