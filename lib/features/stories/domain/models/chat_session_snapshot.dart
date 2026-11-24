// 保存与可变会话分离的设置、角色、回合及草稿快照，不携带凭据。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import 'chat_appearance_overrides.dart';
import 'chat_failure.dart';
import 'chat_plugin_grant.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_turn.dart';

final class ChatSessionSnapshot {
  ChatSessionSnapshot({
    required this.id,
    required CharacterCard character,
    required this.opening,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    required List<ChatTurn> turns,
    this.modelTarget,
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
    Iterable<ChatPluginGrant> pluginGrants = const [],
    List<ChatRoutingCursor> routingCursors = const [],
    this.draft = '',
    this.restoredTurnId,
    this.failure,
    this.wasInterrupted = false,
  }) : character = CharacterCard(
         id: character.id,
         name: character.name,
         description: character.description,
         tags: List<String>.unmodifiable(character.tags),
         openingMessage: character.openingMessage,
         personality: character.personality,
         scenario: character.scenario,
         format: character.format,
         source: character.source,
         hasLorebook: character.hasLorebook,
         portraitPath: character.portraitPath,
       ),
       pluginGrants = ChatPluginGrant.validated(pluginGrants),
       turns = List<ChatTurn>.unmodifiable(turns),
       routingCursors = List<ChatRoutingCursor>.unmodifiable(routingCursors);

  final String id;
  final CharacterCard character;
  final String opening;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int revision;
  final ModelTarget? modelTarget;
  final ChatAppearanceOverrides? appearanceOverrides;
  final ChatResourceSelection resources;
  final List<ChatPluginGrant> pluginGrants;
  final List<ChatTurn> turns;
  final List<ChatRoutingCursor> routingCursors;
  final String draft;
  final String? restoredTurnId;
  final ChatFailureKind? failure;

  /// Load-only recovery signal, never persisted. The owner must mark it dirty.
  final bool wasInterrupted;

  @override
  String toString() =>
      'ChatSessionSnapshot($id, revision: $revision, <redacted>)';
}
