// 验证替代开场白的会话隔离、保存恢复、失败重试与生成门禁。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_message_edit.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'greeting-flow',
  name: '青禾',
  description: '',
  tags: [],
  openingMessage: '默认 {{char}}',
  alternateGreetings: ['你好，{{user}}。', ''],
);

void main() {
  late MemoryChatSessionRepository storage;
  late MemoryChatGenerationRepository transport;
  late MemoryModelConnectionRepository connections;
  late ChatViewModel model;

  setUp(() async {
    storage = MemoryChatSessionRepository();
    transport = MemoryChatGenerationRepository();
    connections = MemoryModelConnectionRepository()
      ..connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'synthetic-test-key',
        modelId: 'test-model',
      );
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: _card,
    );
    await model.ready;
    await model.flush();
  });

  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  test(
    'selection persists raw text, preserves draft and stays session scoped',
    () async {
      final original = model.currentSession!;
      model.setDraft('保留草稿');
      final draftRevision = original.draftRevision;
      expect(model.selectOpening(model.captureSettings()!, 1), isTrue);
      await model.flush();
      expect(original.id, model.sessionId);
      expect(original.draft, '保留草稿');
      expect(original.draftRevision, draftRevision);
      expect(original.turns, isEmpty);
      expect(original.openingText, '你好，User。');
      expect(transport.calls, isEmpty);
      expect(connections.saveAttempts, 0);
      final snapshot = storage.records[original.id]!;
      final decoded = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(snapshot),
        fileId: original.id,
      );
      expect(decoded.opening, '你好，{{user}}。');
      expect(decoded.character.openingMessage, '默认 {{char}}');
      expect(decoded.draft, '保留草稿');

      model.newSession();
      expect(model.currentSession!.opening, '默认 {{char}}');
      model.openSession(original.id);
      expect(model.currentSession!.opening, '你好，{{user}}。');
      final cold = ChatViewModel(
        connections: connections,
        generation: transport,
        sessions: storage,
      );
      await model.flush();
      await cold.ready;
      cold.openSession(original.id);
      expect(cold.currentSession!.openingText, '你好，User。');
      expect(cold.draft, '保留草稿');
      cold.dispose();
      await cold.flush();
    },
  );

  test(
    'same choice and invalid indices do not write; stale tokens cannot select',
    () async {
      final token = model.captureSettings()!;
      final attempts = storage.saveAttempts;
      final revision = model.currentSession!.revision;
      expect(model.selectOpening(token, 0), isTrue);
      expect(model.selectOpening(token, -1), isFalse);
      expect(model.selectOpening(token, 3), isFalse);
      expect(model.currentSession!.revision, revision);
      expect(storage.saveAttempts, attempts);
      model.newSession();
      model.openSession(token.sessionId);
      expect(model.selectOpening(token, 1), isFalse);
      expect(model.currentSession!.opening, _card.openingMessage);
    },
  );

  test(
    'save failure retains selection and explicit retry commits it',
    () async {
      storage.failSave = true;
      expect(model.selectOpening(model.captureSettings()!, 1), isTrue);
      await model.flush();
      expect(model.currentSession!.saveFailed, isTrue);
      expect(model.currentSession!.opening, '你好，{{user}}。');
      expect(storage.records[model.sessionId]!.opening, '默认 {{char}}');
      storage.failSave = false;
      expect(await model.retrySave(), isTrue);
      expect(storage.records[model.sessionId]!.opening, '你好，{{user}}。');
      expect(transport.calls, isEmpty);
    },
  );

  test(
    'blank greeting survives serialization without an empty history message',
    () async {
      expect(model.selectOpening(model.captureSettings()!, 2), isTrue);
      await model.flush();
      final snapshot = storage.records[model.sessionId]!;
      expect(
        ChatSessionMapper.decode(
          ChatSessionMapper.encodeBytes(snapshot),
          fileId: snapshot.id,
        ).opening,
        isEmpty,
      );
    },
  );

  test('greeting choice invalidates old editor and custom edits refresh cached text', () async {
    final oldEdit = model.captureMessageEdit(ChatMessagePart.opening)!;
    expect(model.selectOpening(model.captureSettings()!, 1), isTrue);
    expect(
      await model.saveMessageEdit(oldEdit, '迟到的改动'),
      ChatMessageEditResult.stale,
    );
    expect(model.currentSession!.openingText, '你好，User。');
    final currentEdit = model.captureMessageEdit(ChatMessagePart.opening)!;
    expect(
      await model.saveMessageEdit(currentEdit, '自定义 {{char}}'),
      ChatMessageEditResult.saved,
    );
    expect(model.currentSession!.openingIndex, -1);
    expect(model.currentSession!.openingText, '自定义 青禾');
    expect(model.selectOpening(model.captureSettings()!, 0), isTrue);
    expect(model.currentSession!.openingText, '默认 青禾');
    expect(model.character!.openingMessage, '默认 {{char}}');
    expect(transport.calls, isEmpty);
  });

  test(
    'acceptance save and later turns lock greeting even after stopping',
    () async {
      final gate = Completer<void>();
      storage.saveBarrier = gate.future;
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      expect(model.send('你好'), isTrue);
      expect(model.canChangeOpening, isFalse);
      expect(model.selectOpening(model.captureSettings()!, 1), isFalse);
      for (var index = 0; index < 10 && model.turns.isEmpty; index++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(model.turns, isNotEmpty);
      model.stop();
      expect(model.selectOpening(model.captureSettings()!, 1), isFalse);
      storage.saveBarrier = null;
      gate.complete();
      await model.flush();
      await Future<void>.delayed(Duration.zero);
      expect(model.turns, isNotEmpty);
      expect(model.canChangeOpening, isFalse);
      expect(model.selectOpening(model.captureSettings()!, 1), isFalse);
      expect(model.currentSession!.opening, '默认 {{char}}');
    },
  );
}
