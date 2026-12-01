// 验证群聊卡片快照、配置和实际发言者可随会话保存、还原和分支保留。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/services/chat_session_fork.dart';
import '../../../../support/chat_session_storage_fixture.dart';

ChatSession _groupSession() {
  final session = ChatSession.fromSnapshot(storageSnapshot());
  final bob = ChatGroupMember(character: const CharacterCard(id: 'bob', name: 'Bob',
    description: 'Bob-specific-description', tags: [], openingMessage: ''), trigger: false);
  session.group = ChatGroup(members: [ChatGroupMember(character: session.character), bob],
    turnMode: ChatGroupTurnMode.manual, manualSpeakerId: 'bob');
  final stream = session.messageStream;
  final target = stream.turnLinks.last.assistantMessageId;
  session.replaceMessageStream(stream.copyWith(messages: [
    for (final message in stream.messages)
      message.id == target ? bob.tagAssistant(message) : message,
  ]));
  return session;
}

void main() {
  test('codec preserves independent group snapshots and actual speaker identity', () {
    final session = _groupSession();
    final restored = ChatSession.fromSnapshot(ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(session.snapshot()), fileId: session.id));
    expect(restored.group, session.group);
    expect(restored.group!.members.last.character.description, 'Bob-specific-description');
    expect(restored.group!.members.last.trigger, isFalse);
    expect(restored.group!.manualSpeakerId, 'bob');
    final target = restored.messageStream.turnLinks.last.assistantMessageId;
    final message = restored.messageStream.messages.firstWhere((item) => item.id == target);
    expect(message.name, 'Bob');
    expect(ChatGroupSpeaker.of(message), 'bob');
    expect(restored.lastGroupSpeakerId, 'bob');
  });

  test('fork retains group settings snapshots and actual speaker on copied records', () {
    final source = _groupSession();
    final oldTarget = source.messageStream.turnLinks.last.assistantMessageId;
    var sequence = 0;
    final fork = forkChatSession(source.snapshot(), turnId: source.turns.last.id,
      nextId: (prefix) => '$prefix-${++sequence}', now: DateTime.utc(2026, 12))!;
    expect(fork.group, source.group);
    expect(fork.group!.members.last.character.description, 'Bob-specific-description');
    final target = fork.messageStream.turnLinks.last.assistantMessageId;
    expect(target, isNot(oldTarget));
    final copied = fork.messageStream.messages.firstWhere((message) => message.id == target);
    expect(copied.name, 'Bob');
    expect(ChatGroupSpeaker.of(copied), 'bob');
    expect(ChatSession.fromSnapshot(fork).lastGroupSpeakerId, 'bob');
  });

  test('active member card and group identity enter assembled request', () {
    final session = _groupSession();
    final messages = session.requestFor(const [ChatMessage(role: ChatMessageRole.user, content: 'hello')]);
    final content = messages.map((message) => message.content).join('\n');
    expect(content, contains('Bob-specific-description'));
    expect(content, contains('Bob'));
    expect(session.promptCharacter.id, 'bob');
  });

  test('duplicate group identities in persisted records are rejected', () {
    final session = _groupSession();
    final document = ChatSessionMapper.encode(session.snapshot());
    final group = document['group'] as Map;
    final members = group['members'] as List;
    members.add(members.first);
    expect(() => ChatSessionMapper.decode(utf8.encode(jsonEncode(document)), fileId: session.id),
      throwsA(isA<ChatSessionFailure>()));
  });
}
