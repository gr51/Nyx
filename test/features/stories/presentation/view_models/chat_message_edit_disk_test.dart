// 验证消息编辑写入真实会话文件后可冷启动恢复，草稿及历史请求保持一致。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_message_edit.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  for (final restored in [false, true]) {
    test(
      'edited bodies and metadata reopen from disk (restored: $restored)',
      () async {
        final directory = await Directory.systemTemp.createTemp('nyx-edit-');
        final storage = LocalChatSessionRepository(
          documentsDirectory: () async => directory,
        );
        final snapshot = messageEditSnapshot(
          status: restored ? ChatTurnStatus.failed : ChatTurnStatus.complete,
          restored: restored,
        );
        await storage.save(snapshot);
        final connections = MemoryModelConnectionRepository();
        final generation = MemoryChatGenerationRepository();
        final model = ChatViewModel(
          connections: connections,
          generation: generation,
          sessions: storage,
        );
        await model.ready;
        model.openSession(snapshot.id);
        final draft = model.draft;
        expect(model.opening, 'Hello Synthetic');
        for (final (part, text) in [
          (ChatMessagePart.opening, 'Edited {{char}}'),
          (ChatMessagePart.user, 'edited question'),
          (ChatMessagePart.assistant, 'edited answer'),
        ]) {
          expect(
            await model.saveMessageEdit(
              model.captureMessageEdit(part, 'turn-edit')!,
              text,
            ),
            ChatMessageEditResult.saved,
          );
        }
        model.dispose();
        await model.flush();
        final cold = ChatViewModel(
          connections: connections,
          generation: generation,
          sessions: LocalChatSessionRepository(
            documentsDirectory: () async => directory,
          ),
        );
        try {
          await cold.ready;
          cold.openSession(snapshot.id);
          final session = cold.currentSession!;
          final turn = cold.turns.single;
          expect(session.opening, 'Edited {{char}}');
          expect(cold.opening, 'Edited Synthetic');
          expect(session.character.openingMessage, 'Hello {{char}}');
          expect(session.title, 'edited question');
          expect(session.preview, 'edited answer');
          expect(session.draft, draft);
          expect(session.restoredTurnId, isNull);
          expect(session.failure, snapshot.failure);
          expect(turn.id, snapshot.turns.single.id);
          expect(turn.status, snapshot.turns.single.status);
          expect(turn.failure, snapshot.turns.single.failure);
          expect(turn.resourcePins, snapshot.turns.single.resourcePins);
          expect(turn.routing!.target, snapshot.turns.single.routing!.target);
          expect(
            turn.routing!.attempts.single.result,
            snapshot.turns.single.routing!.attempts.single.result,
          );
          const pending = ChatTurn(id: 'next-turn', userText: 'next question');
          session.appendTurn(pending);
          expect(
            session.historyFor(pending).map((message) => message.content),
            [
              'Edited Synthetic',
              if (!restored) ...['edited question', 'edited answer'],
              'next question',
            ],
          );
          expect(connections.loadAttempts, 0);
          expect(generation.calls, isEmpty);
        } finally {
          cold.dispose();
          await cold.flush();
          await generation.dispose();
          await directory.delete(recursive: true);
        }
      },
    );
  }
}
