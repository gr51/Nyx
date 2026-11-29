// 验证批量消息可见性变换保留稳定回合身份并忽略生成中的消息。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_batch_visibility.dart';

void main() {
  final now = DateTime.utc(2026);
  final character = CharacterCard(
    id: 'c',
    name: 'C',
    description: '',
    tags: [],
    openingMessage: 'hello',
  );

  test(
    'applies visibility to selected message positions and keeps turn ids',
    () {
      final session = ChatSession(character, id: 's', now: now)
        ..appendTurns([
          ChatTurn.withReplies(
            id: 'a',
            userText: 'u1',
            replies: const [
              ChatReply(text: 'a1', status: ChatTurnStatus.complete),
            ],
          ),
          ChatTurn.withReplies(
            id: 'b',
            userText: 'u2',
            replies: const [
              ChatReply(text: 'a2', status: ChatTurnStatus.complete),
            ],
          ),
        ]);
      final result = applyChatBatchVisibility(
        session: session,
        targets: const [
          ChatBatchVisibilityTarget(part: ChatMessagePart.opening),
          ChatBatchVisibilityTarget(part: ChatMessagePart.user, turnId: 'a'),
          ChatBatchVisibilityTarget(
            part: ChatMessagePart.assistant,
            turnId: 'b',
          ),
        ],
        visibility: ChatMessageVisibility.hidden,
      );
      expect(result.openingVisibility, ChatMessageVisibility.hidden);
      expect(result.turns.map((turn) => turn.id), ['a', 'b']);
      expect(result.turns.first.userVisibility, ChatMessageVisibility.hidden);
      expect(
        result.turns.last.assistantVisibility,
        ChatMessageVisibility.hidden,
      );
      expect(session.turns.first.userVisibility, ChatMessageVisibility.visible);
    },
  );

  test(
    'deleted opening clears its text and generating turns are untouched',
    () {
      final generating = const ChatTurn(id: 'g', userText: 'u');
      final session = ChatSession(character, id: 's', now: now)
        ..appendTurn(generating);
      final result = applyChatBatchVisibility(
        session: session,
        targets: const [
          ChatBatchVisibilityTarget(part: ChatMessagePart.opening),
          ChatBatchVisibilityTarget(
            part: ChatMessagePart.assistant,
            turnId: 'g',
          ),
        ],
        visibility: ChatMessageVisibility.deleted,
      );
      expect(result.opening, isEmpty);
      expect(identical(result.turns.single, session.turns.single), isTrue);
    },
  );
}
