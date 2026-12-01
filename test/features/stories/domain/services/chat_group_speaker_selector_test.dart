// 验证群聊选人只接受正常完成，取消/流错误不误选且释放订阅。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_group_speaker_selector.dart';

final _members = [
  for (final id in ['alice', 'bob'])
    ChatGroupMember(
      character: CharacterCard(
        id: id,
        name: id,
        description: 'private',
        tags: const [],
        openingMessage: '',
      ),
    ),
];
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid',
  apiKey: 'private',
  modelId: 'test',
);

void main() {
  test('normal completion chooses an exact candidate and releases its subscription', () async {
    final repo = _Repository();
    final selector = ChatGroupSpeakerSelector(repo);
    final picked = selector.select(
      connection: _connection,
      candidates: _members,
      recentLines: const ['User: hello'],
    );
    repo.controller.add(const ChatTextDelta('bob'));
    repo.controller.add(const ChatCompleted(ChatFinishReason.stop));
    expect((await picked)?.id, 'bob');
    expect(repo.cancelCount, 1);
    expect(repo.subscriptionCancelled, isTrue);
    expect(repo.controller.hasListener, isFalse);
    await repo.controller.close();
  });

  test('events.onError rejects even a previously valid name and releases the stream', () async {
    final repo = _Repository();
    final selector = ChatGroupSpeakerSelector(repo);
    final picked = selector.select(
      connection: _connection,
      candidates: _members,
      recentLines: const [],
    );
    repo.controller.add(const ChatTextDelta('alice'));
    repo.controller.addError(StateError('transport failure'));
    expect(await picked, isNull);
    expect(repo.cancelCount, 1);
    expect(repo.subscriptionCancelled, isTrue);
    expect(repo.controller.hasListener, isFalse);
    await repo.controller.close();
  });

  test(
    'cancellation rejects buffered valid output and releases exactly once',
    () async {
      final repo = _Repository();
      final selector = ChatGroupSpeakerSelector(repo);
      final picked = selector.select(
        connection: _connection,
        candidates: _members,
        recentLines: const [],
      );
      repo.controller.add(const ChatTextDelta('alice'));
      selector.cancel();
      selector.cancel();
      expect(await picked, isNull);
      expect(repo.cancelCount, 1);
      expect(repo.subscriptionCancelled, isTrue);
      expect(repo.controller.hasListener, isFalse);
      expect(
        await selector.select(
          connection: _connection,
          candidates: _members,
          recentLines: const [],
        ),
        isNull,
      );
      await repo.controller.close();
    },
  );

  test(
    'EOF without a completion event never promotes partial output',
    () async {
      final repo = _Repository();
      final picked = ChatGroupSpeakerSelector(repo).select(
        connection: _connection,
        candidates: _members,
        recentLines: const [],
      );
      repo.controller.add(const ChatTextDelta('alice'));
      await repo.controller.close();
      expect(await picked, isNull);
      expect(repo.cancelCount, 1);
      expect(repo.controller.hasListener, isFalse);
    },
  );

  test('truncated and invalid completions never choose a candidate', () async {
    for (final reason in ChatFinishReason.values) {
      final repo = _Repository();
      final picked = ChatGroupSpeakerSelector(repo).select(
        connection: _connection,
        candidates: _members,
        recentLines: const [],
      );
      repo.controller.add(
        ChatTextDelta(reason == ChatFinishReason.stop ? 'unknown' : 'alice'),
      );
      repo.controller.add(ChatCompleted(reason));
      expect(await picked, isNull);
      expect(repo.cancelCount, 1);
      expect(repo.controller.hasListener, isFalse);
      await repo.controller.close();
    }
  });
}

final class _Repository implements ChatGenerationRepository, ChatGeneration {
  _Repository() {
    controller = StreamController<ChatGenerationEvent>(
      onCancel: () {
        subscriptionCancelled = true;
      },
    );
  }
  late final StreamController<ChatGenerationEvent> controller;
  int cancelCount = 0;
  bool subscriptionCancelled = false;
  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => this;
  @override
  Stream<ChatGenerationEvent> get events => controller.stream;
  @override
  void cancel() {
    cancelCount++;
  }
}
