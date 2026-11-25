// 保存与可变会话分离的设置、角色、回合及草稿快照，不携带凭据。
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import 'chat_appearance_overrides.dart';
import 'chat_character_overrides.dart';
import 'chat_failure.dart';
import 'chat_message_visibility.dart';
import 'chat_plugin_grant.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_sampling_overrides.dart';
import 'chat_session_note.dart';
import 'chat_turn.dart';
import 'chat_worldbook_settings.dart';

final class ChatSessionSnapshot {
  ChatSessionSnapshot({
    required this.id,
    required CharacterCard character,
    required this.opening,
    this.openingVisibility = ChatMessageVisibility.visible,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    required List<ChatTurn> turns,
    this.customTitle,
    this.sessionNote = const ChatSessionNote(),
    this.characterOverrides = const ChatCharacterOverrides(),
    this.samplingOverrides = const ChatSamplingOverrides.empty(),
    this.modelTarget,
    this.personaId,
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
    this.worldbookSettings = const ChatWorldbookSettings.defaults(),
    this.worldbookTiming,
    Iterable<ChatPluginGrant> pluginGrants = const [],
    List<ChatRoutingCursor> routingCursors = const [],
    this.draft = '',
    this.restoredTurnId,
    this.failure,
    this.wasInterrupted = false,
  }) : character = character.frozen(),
       pluginGrants = ChatPluginGrant.validated(pluginGrants),
       turns = List<ChatTurn>.unmodifiable(turns),
       routingCursors = List<ChatRoutingCursor>.unmodifiable(routingCursors);

  final String id;
  final CharacterCard character;
  final String opening;
  final ChatMessageVisibility openingVisibility;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int revision;
  final String? customTitle;
  final ChatSessionNote sessionNote;
  final ChatCharacterOverrides characterOverrides;
  final ChatSamplingOverrides samplingOverrides;
  final ModelTarget? modelTarget;

  /// The persona this conversation chose; null follows the default one.
  final String? personaId;
  final ChatAppearanceOverrides? appearanceOverrides;
  final ChatResourceSelection resources;
  final WorldbookTimingCheckpoint? worldbookTiming;
  final ChatWorldbookSettings worldbookSettings;
  final List<ChatPluginGrant> pluginGrants;
  final List<ChatTurn> turns;
  final List<ChatRoutingCursor> routingCursors;
  final String draft;
  final String? restoredTurnId;
  final ChatFailureKind? failure;

  /// Load-only recovery signal, never persisted. The owner must mark it dirty.
  final bool wasInterrupted;

  /// A copy with the given fields replaced; a null argument keeps the field.
  ChatSessionSnapshot copyWith({
    CharacterCard? character,
    List<ChatTurn>? turns,
    String? draft,
    String? restoredTurnId,
    ChatFailureKind? failure,
    bool? wasInterrupted,
  }) => ChatSessionSnapshot(
    id: id,
    character: character ?? this.character,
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
    turns: turns ?? this.turns,
    routingCursors: routingCursors,
    draft: draft ?? this.draft,
    restoredTurnId: restoredTurnId ?? this.restoredTurnId,
    failure: failure ?? this.failure,
    wasInterrupted: wasInterrupted ?? this.wasInterrupted,
  );

  @override
  String toString() =>
      'ChatSessionSnapshot($id, revision: $revision, <redacted>)';
}
