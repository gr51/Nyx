// 验证领域快照和加载结果与可变源分离，存储异常只暴露分类。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_sessions_load_result.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('snapshot detaches character, tags and turn list', () {
    final tags = ['original'];
    final character = storageCharacter(tags: tags);
    final turns = <ChatTurn>[
      const ChatTurn(id: 'turn-1', userText: 'private text'),
    ];
    final snapshot = storageSnapshot(character: character, turns: turns);
    tags.add('late mutation');
    turns.clear();

    expect(identical(snapshot.character, character), isFalse);
    expect(snapshot.character.tags, ['original']);
    expect(snapshot.turns, hasLength(1));
    expect(() => snapshot.character.tags.add('change'), throwsUnsupportedError);
    expect(() => snapshot.turns.clear(), throwsUnsupportedError);
    expect(snapshot.wasInterrupted, isFalse);
    expect(snapshot.toString(), isNot(contains('private text')));
    expect(snapshot.toString(), isNot(contains('合成角色')));
  });

  test('load result detaches its session list and keeps warning', () {
    final input = <ChatSessionSnapshot>[storageSnapshot()];
    final result = ChatSessionsLoadResult(
      sessions: input,
      hasUnreadableRecords: true,
    );
    input.clear();
    expect(result.sessions, hasLength(1));
    expect(result.hasUnreadableRecords, isTrue);
    expect(() => result.sessions.clear(), throwsUnsupportedError);
  });

  for (final kind in ChatSessionFailureKind.values) {
    test('storage failure ${kind.name} contains only a category', () {
      expect(
        ChatSessionFailure(kind).toString(),
        'ChatSessionFailure(${kind.name})',
      );
    });
  }
}
