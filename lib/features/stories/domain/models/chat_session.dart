// 保存单个对话的设置、内存状态和草稿版本，向存储提供独立快照。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import '../services/chat_context_builder.dart';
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
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
  }) : opening = character.openingForChat,
       createdAt = now,
       updatedAt = now;

  ChatSession.fromSnapshot(ChatSessionSnapshot snapshot)
    : id = snapshot.id,
      character = snapshot.character,
      opening = snapshot.opening,
      createdAt = snapshot.createdAt,
      updatedAt = snapshot.updatedAt,
      modelTarget = snapshot.modelTarget,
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
  final String opening;
  final DateTime createdAt;
  DateTime updatedAt;
  ModelTarget? modelTarget;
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

  String get title => turns.isEmpty ? '新对话' : turns.first.userText;
  String get preview {
    if (turns.isEmpty) return draft.isEmpty ? opening : draft;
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
    appearanceOverrides: appearanceOverrides,
    resources: resources,
    pluginGrants: pluginGrants,
    turns: turns,
    routingCursors: routingCursors,
    draft: draft,
    restoredTurnId: restoredTurnId,
    failure: failure,
  );

  List<ChatMessage> messagesFor(ChatTurn pending) => buildChatContext(
    character: character,
    opening: opening,
    turns: turns,
    pending: pending,
  );
}
