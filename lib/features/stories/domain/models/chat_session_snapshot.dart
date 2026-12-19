// 保存独立消息流及会话设置快照，并为旧调用者提供只读回合投影。
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';

import 'chat_appearance_overrides.dart';
import 'chat_auto_summary.dart';
import 'chat_compaction.dart';
import 'chat_character_overrides.dart';
import 'chat_failure.dart';
import 'chat_group.dart';
import 'chat_message_visibility.dart';
import 'chat_message_stream.dart';
import 'chat_plugin_grant.dart';
import 'chat_resource_selection.dart';
import 'chat_routing.dart';
import 'chat_sampling_overrides.dart';
import 'chat_session_note.dart';
import 'chat_story_script.dart';
import 'chat_turn.dart';
import 'chat_worldbook_settings.dart';

final class ChatSessionSnapshot {
  ChatSessionSnapshot({
    required this.id,
    required CharacterCard character,
    required String opening,
    ChatMessageVisibility openingVisibility = ChatMessageVisibility.visible,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
    required List<ChatTurn> turns,
    ChatMessageStream? messageStream,
    this.customTitle,
    this.sessionNote = const ChatSessionNote(),
    this.storyScript = const ChatStoryScript.empty(),
    this.characterOverrides = const ChatCharacterOverrides(),
    this.samplingOverrides = const ChatSamplingOverrides.empty(),
    this.autoSummary = const ChatAutoSummary(),
    this.compaction = const ChatCompaction.empty(),
    this.modelTarget,
    this.thinkingModeOverride,
    this.personaId,
    this.appearanceOverrides,
    this.resources = const ChatResourceSelection.empty(),
    this.worldbookSettings = const ChatWorldbookSettings.defaults(),
    this.group,
    this.worldbookTiming,
    Iterable<ChatPluginGrant> pluginGrants = const [],
    this.pluginGenerationMode = PluginGenerationMode.trusted,
    List<ChatRoutingCursor> routingCursors = const [],
    this.draft = '',
    this.restoredTurnId,
    this.failure,
    this.wasInterrupted = false,
  }) : character = character.frozen(),
       opening = messageStream == null ? opening : messageStream.opening?.mes ?? '',
       openingVisibility = messageStream?.openingVisibility ?? openingVisibility,
       _messageStream = messageStream,
       pluginGrants = ChatPluginGrant.validated(pluginGrants),
       turns = messageStream?.projectTurns() ?? List<ChatTurn>.unmodifiable(turns),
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
  final ChatStoryScript storyScript;
  final ChatCharacterOverrides characterOverrides;
  final ChatSamplingOverrides samplingOverrides;
  final ChatAutoSummary autoSummary;
  final ChatCompaction compaction;
  final ModelTarget? modelTarget;

  /// 会话级思考模式覆盖；null 表示沿用当前模型供应商配置。
  final ThinkingMode? thinkingModeOverride;

  /// The persona this conversation chose; null follows the default one.
  final String? personaId;
  final ChatAppearanceOverrides? appearanceOverrides;
  final ChatResourceSelection resources;
  final WorldbookTimingCheckpoint? worldbookTiming;
  final ChatWorldbookSettings worldbookSettings;

  /// 群聊配置与成员快照；null 表示单角色会话。
  final ChatGroup? group;
  final List<ChatPluginGrant> pluginGrants;
  final PluginGenerationMode pluginGenerationMode;
  final List<ChatTurn> turns;
  final ChatMessageStream? _messageStream;

  ChatMessageStream get messageStream => _messageStream ?? ChatMessageStream.fromTurns(
    opening: opening, openingVisibility: openingVisibility, turns: turns,
    characterName: character.name, createdAt: createdAt,
  );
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
    ChatMessageStream? messageStream,
    String? draft,
    String? restoredTurnId,
    ChatFailureKind? failure,
    bool? wasInterrupted,
    PluginGenerationMode? pluginGenerationMode,
    ChatGroup? group,
    bool clearGroup = false,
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
    storyScript: storyScript,
    characterOverrides: characterOverrides,
    samplingOverrides: samplingOverrides,
    autoSummary: autoSummary,
    compaction: compaction,
    modelTarget: modelTarget,
    thinkingModeOverride: thinkingModeOverride,
    personaId: personaId,
    appearanceOverrides: appearanceOverrides,
    resources: resources,
    worldbookTiming: worldbookTiming,
    worldbookSettings: worldbookSettings,
    group: clearGroup ? null : group ?? this.group,
    pluginGrants: pluginGrants,
    pluginGenerationMode: pluginGenerationMode ?? this.pluginGenerationMode,
    turns: turns ?? this.turns,
    messageStream: messageStream ?? (turns == null ? _messageStream : this.messageStream.reconcile(
      opening: opening, openingVisibility: openingVisibility, turns: turns,
      characterName: (character ?? this.character).name, createdAt: createdAt,
    )),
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
