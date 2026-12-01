// 验证可见性与已接受编辑、旧操作身份、历史和持久化字段共存。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  late ChatViewModel model;
  late MemoryChatGenerationRepository generation;
  setUp(() async {
    final storage = MemoryChatSessionRepository();
    final snapshot = messageEditSnapshot();
    storage.records[snapshot.id] = snapshot;
    generation = MemoryChatGenerationRepository();
    model = ChatViewModel(connections: MemoryModelConnectionRepository(),
        generation: generation, sessions: storage);
    await model.ready;
    model.openSession(snapshot.id);
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await generation.dispose();
  });

  test('hidden reply survives editing and is excluded from history', () async {
    final target = model.captureMessage(ChatMessagePart.assistant, 'turn-edit')!;
    expect(model.setMessageVisibility(target, ChatMessageVisibility.hidden), isTrue);
    final edit = model.captureMessageEdit(ChatMessagePart.assistant, 'turn-edit')!;
    await model.saveMessageEdit(edit, 'new raw reply');
    final turn = model.turns.single;
    expect(turn.assistantVisibility, ChatMessageVisibility.hidden);
    expect(turn.assistantText, 'new raw reply');
    // 投影重建列表，但资源身份与修订必须逐项保持。
    expect(turn.resourcePins, equals(target.turn!.resourcePins));
    final history = model.currentSession!.historyFor(
        const ChatTurn(id: 'turn-next', userText: 'next'));
    expect(history.map((message) => message.content), isNot(contains('new raw reply')));
    expect(model.setMessageVisibility(target, ChatMessageVisibility.visible), isFalse);
  });

  test('deleted reply cannot be edited or revived and sibling remains', () {
    final target = model.captureMessage(ChatMessagePart.assistant, 'turn-edit')!;
    model.setMessageVisibility(target, ChatMessageVisibility.deleted);
    expect(model.captureMessageEdit(ChatMessagePart.assistant, 'turn-edit'), isNull);
    final restored = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(model.currentSession!.snapshot()),
        fileId: model.sessionId!);
    expect(restored.turns.single.assistantText, '');
    expect(restored.turns.single.userText, 'original user');
    expect(restored.turns.single.withText(assistantText: 'old').assistantText, '');
  });

  test('deletion removes messages from worldbook counting and keeps retry boundaries', () {
    final session = model.currentSession!;
    const pending = ChatTurn(id: 'turn-next', userText: 'next');
    final before = session.worldbookMessageCountFor(pending);
    model.setMessageVisibility(model.captureMessage(ChatMessagePart.opening)!,
        ChatMessageVisibility.deleted);
    model.setMessageVisibility(model.captureMessage(ChatMessagePart.user, 'turn-edit')!,
        ChatMessageVisibility.deleted);
    model.setMessageVisibility(model.captureMessage(ChatMessagePart.assistant, 'turn-edit')!,
        ChatMessageVisibility.deleted);
    expect(session.turns.length, 1);
    // 世界书按规范历史计数：隐藏/删除的记录不再计入。
    expect(before, 4);
    expect(session.worldbookMessageCountFor(pending), 1);
    expect(session.worldbookMessageCountFor(session.turns.single), 1);
  });

  test('opening menu becomes stale after edit and deletion blocks greeting restore', () async {
    final target = model.captureMessage(ChatMessagePart.opening)!;
    final edit = model.captureMessageEdit(ChatMessagePart.opening)!;
    await model.saveMessageEdit(edit, 'changed opening');
    expect(model.setMessageVisibility(target, ChatMessageVisibility.deleted), isFalse);
    model.setMessageVisibility(model.captureMessage(ChatMessagePart.opening)!,
        ChatMessageVisibility.deleted);
    expect(model.currentSession!.selectOpening(0), isFalse);
  });

  test('legacy v8 defaults visible; current schema rejects deleted retained text', () {
    final document = legacySessionDocument(messageEditSnapshot());
    document['version'] = 8;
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
    final restored = ChatSessionMapper.decode(utf8.encode(jsonEncode(document)),
        fileId: 'session-edit');
    expect(restored.turns.single.assistantVisibility, ChatMessageVisibility.visible);
    final invalid = ChatSessionMapper.encode(restored);
    (invalid['turnLinks'] as List).first['assistantVisibility'] = 'deleted';
    expect(() => ChatSessionMapper.decode(utf8.encode(jsonEncode(invalid)),
        fileId: 'session-edit'), throwsA(anything));
  });
}
