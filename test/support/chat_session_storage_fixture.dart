// 为会话存储测试提供不含真实资料的角色和完整快照。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';

/// Synthetic v15 document assembled from the explicit compatibility projection.
/// Never used by production writes; legacy tests must not just relabel v17.
Map<String, dynamic> legacySessionDocument(ChatSessionSnapshot snapshot) {
  final document = Map<String, dynamic>.from(ChatSessionMapper.encode(snapshot));
  restoreLegacyTurnFields(document);
  document['version'] = 15;
  return document;
}

void restoreLegacyTurnFields(Map<String, dynamic> document) {
  if (!document.containsKey('messages')) {
    return;
  }
  final messages = {for (final raw in document['messages'] as List)
    (raw as Map)['id']: raw};
  document['opening'] = (messages[document['openingMessageId']] as Map?)?['mes'] ?? '';
  final turns = <Map<String, Object?>>[];
  for (final raw in document['turnLinks'] as List) {
    final link = raw as Map<String, Object?>;
    final turn = <String, Object?>{
      ...link,
      'userText': (messages[link['userMessageId']] as Map)['mes'],
      'assistantText': (messages[link['assistantMessageId']] as Map)['mes'],
    };
    turn.remove('userMessageId');
    turn.remove('assistantMessageId');
    turn.remove('replyStates');
    turns.add(turn);
  }
  document['turns'] = turns;
  for (final key in ['messages', 'turnLinks', 'openingMessageId', 'chatMetadata', 'characterVariables']) {
    document.remove(key);
  }
}

/// Synthetic v16 document assembled from a v17 encoded document for v16 schema tests.
Map<String, dynamic> v16SessionDocument(ChatSessionSnapshot snapshot) {
  final document = Map<String, dynamic>.from(ChatSessionMapper.encode(snapshot));
  final messages = {
    for (final raw in document['messages'] as List) (raw as Map)['id']: raw as Map,
  };
  document['opening'] = (messages[document['openingMessageId']])?['mes'] ?? '';
  final turns = <Map<String, Object?>>[];
  for (final raw in document['turnLinks'] as List) {
    final link = raw as Map<String, Object?>;
    final user = messages[link['userMessageId']]!;
    final assistant = messages[link['assistantMessageId']]!;
    final swipes = (assistant['swipes'] as List).cast<String>();
    final replyStates = link['replyStates'] as List?;
    turns.add(<String, Object?>{
      'id': link['id'],
      'userText': user['mes'],
      'userVisibility': link['userVisibility'],
      'assistantVisibility': link['assistantVisibility'],
      'selectedReply': assistant['swipeId'],
      'replies': [
        for (var i = 0; i < swipes.length; i++)
          replyStates != null
              ? <String, Object?>{
                  ...(replyStates[i] as Map<String, Object?>),
                  'assistantText': swipes[i],
                }
              : <String, Object?>{
                  'assistantText': swipes[i],
                  'status': link['status'],
                  'failure': link['failure'],
                  'routing': link['routing'],
                  'resources': link['resources'],
                  'sampling': link['sampling'],
                },
      ],
    });
  }
  document['turns'] = turns;
  for (final key in ['messages', 'turnLinks', 'openingMessageId', 'chatMetadata', 'characterVariables']) {
    document.remove(key);
  }
  document['version'] = 16;
  return document;
}

CharacterCard storageCharacter({
  String id = 'synthetic-character',
  CharacterCardFormat format = CharacterCardFormat.v2,
  List<String> tags = const ['合成', '测试'],
  String? portraitPath,
}) => CharacterCard(
  id: id,
  name: '合成角色',
  description: '仅用于存储测试的描述。',
  personality: '耐心、友善。',
  scenario: '合成场景。',
  tags: tags,
  openingMessage: '你好，我是 {{char}}。',
  format: format,
  hasLorebook: true,
  portraitPath: portraitPath,
);

/// Removes session fields introduced after v8 for legacy fixtures.
void stripFieldsAfterV8(Map<String, dynamic> document) {
  document.remove('worldbookTiming');
  document.remove('worldbookSettings');
  document.remove('sessionNote');
  document.remove('characterOverrides');
  stripSamplingFields(document);
  document.remove('customTitle');
  document.remove('openingVisibility');
  for (final turn in document['turns'] as List) {
    (turn as Map).remove('userVisibility');
    turn.remove('assistantVisibility');
  }
}

void stripSamplingFields(Map<String, dynamic> document) {
  restoreLegacyTurnFields(document);
  flattenReplyFields(document);
  document.remove('samplingOverrides');
  for (final turn in document['turns'] as List) {
    (turn as Map).remove('sampling');
  }
}

/// Restores the single flat reply layout used through v15.
void flattenReplyFields(Map<String, dynamic> document) {
  restoreLegacyTurnFields(document);
  for (final entry in (document['turns'] as List? ?? const [])) {
    final turn = entry as Map;
    final replies = turn.remove('replies') as List?;
    final selected = turn.remove('selectedReply') as int?;
    if (replies != null) {
      turn.addAll(replies[selected ?? 0] as Map);
    }
  }
}

void stripFieldsAfterV7(Map<String, dynamic> document) {
  stripFieldsAfterV8(document);
  (document['resources'] as Map?)?.remove('characterWorldbook');
}

/// Removes what versions 1-5 did not store yet: the card's prompt fields
/// (added in 6), the persona reference (added in 7) and what came later.
void stripFieldsAfterV5(Map<String, dynamic> document) {
  stripFieldsAfterV7(document);
  document.remove('personaId');
  (document['character'] as Map)
    ..remove('systemPrompt')
    ..remove('postHistoryInstructions')
    ..remove('messageExample')
    ..remove('alternateGreetings')
    ..remove('depthPrompt');
}

ChatSessionSnapshot storageSnapshot({
  String id = 'session-synthetic-1',
  int revision = 1,
  CharacterCard? character,
  DateTime? createdAt,
  DateTime? updatedAt,
  String? opening,
  String? personaId,
  String draft = '未发送草稿',
  List<ChatTurn> turns = const [
    ChatTurn(
      id: 'turn-1',
      userText: '合成问题',
      assistantText: '合成回复',
      status: ChatTurnStatus.complete,
    ),
  ],
  String? restoredTurnId,
  ChatFailureKind? failure,
  bool wasInterrupted = false,
}) {
  final card = character ?? storageCharacter();
  return ChatSessionSnapshot(
    id: id,
    character: card,
    opening: opening ?? card.openingMessage,
    createdAt: createdAt ?? DateTime.utc(2026, 1, 1),
    updatedAt: updatedAt ?? DateTime.utc(2026, 1, 1, 0, 0, revision),
    revision: revision,
    personaId: personaId,
    turns: turns,
    draft: draft,
    restoredTurnId: restoredTurnId,
    failure: failure,
    wasInterrupted: wasInterrupted,
  );
}
