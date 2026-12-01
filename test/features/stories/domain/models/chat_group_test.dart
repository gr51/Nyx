// 验证群聊成员顺序、静音、手动/模型候选与消息身份标记。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';
import 'package:nyx/features/stories/domain/models/chat_group_speaker_pick.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';

ChatGroupMember _member(String id, {bool muted = false, bool trigger = true}) =>
    ChatGroupMember(
      character: CharacterCard(
        id: id,
        name: id,
        description: 'description-$id',
        tags: const [],
        openingMessage: '',
      ),
      muted: muted,
      trigger: trigger,
    );

void main() {
  test('round robin skips muted members and wraps deterministically', () {
    final group = ChatGroup(
      members: [_member('a'), _member('b', muted: true), _member('c')],
    );
    expect(group.nextSpeaker()?.id, 'a');
    expect(group.nextSpeaker(lastSpeakerId: 'a')?.id, 'c');
    expect(group.nextSpeaker(lastSpeakerId: 'c')?.id, 'a');
    expect(
      group.withMuted('a', true).withMuted('c', true).nextSpeaker(),
      isNull,
    );
  });
  test('manual and model choices enforce mute and trigger separately', () {
    final group = ChatGroup(
      members: [
        _member('a', trigger: false),
        _member('b'),
        _member('c', muted: true),
      ],
      turnMode: ChatGroupTurnMode.manual,
      manualSpeakerId: 'a',
    );
    expect(group.manualSpeaker?.id, 'a');
    expect(group.modelCandidates.map((member) => member.id), ['b']);
    expect(group.withMuted('a', true).manualSpeaker, isNull);
    expect(group.withManualSpeaker('missing').manualSpeaker, isNull);
  });
  test(
    'reorder and removal retain independent settings and immutable snapshots',
    () {
      final source = [_member('a'), _member('b'), _member('c')];
      final group = ChatGroup(members: source, manualSpeakerId: 'b');
      source.clear();
      expect(group.members, hasLength(3));
      expect(group.moveMember(0, 2).members.map((member) => member.id), [
        'b',
        'c',
        'a',
      ]);
      expect(group.withoutMember('b').manualSpeakerId, isNull);
      expect(
        () => ChatGroup(members: [_member('a'), _member('a')]),
        throwsArgumentError,
      );
      expect(
        () => ChatGroup(members: [_member('a')]).withoutMember('a'),
        throwsArgumentError,
      );
      expect(() => group.members.clear(), throwsUnsupportedError);
    },
  );
  test(
    'speaker tagging preserves alternatives metadata and all record identities',
    () {
      final record = ChatMessageRecord(
        id: 'msg-message',
        role: ChatMessageRole.assistant,
        name: 'old',
        mes: 'chosen',
        hidden: true,
        createdAt: DateTime.utc(2026),
        swipes: const ['first', 'chosen'],
        swipeId: 1,
        candidateIds: const ['candidate-1', 'candidate-2'],
        variables: const [
          {'a': 1},
          {'a': 2},
        ],
        swipeInfo: const [
          {},
          {'source': 'test'},
        ],
        extra: const {'extension': true},
      );
      final tagged = _member('b').tagAssistant(record);
      expect(tagged.id, record.id);
      expect(tagged.candidateIds, record.candidateIds);
      expect(tagged.variables, record.variables);
      expect(tagged.swipeInfo, record.swipeInfo);
      expect(tagged.swipes, record.swipes);
      expect(tagged.hidden, isTrue);
      expect(tagged.name, 'b');
      expect(ChatGroupSpeaker.of(tagged), 'b');
      expect(tagged.extra['extension'], isTrue);
    },
  );
  test(
    'model output parser accepts only unambiguous bounded candidate identities',
    () {
      final candidates = [_member('a'), _member('b')];
      expect(ChatGroupSpeakerPick.parse('b', candidates)?.id, 'b');
      expect(ChatGroupSpeakerPick.parse('someone else', candidates), isNull);
      expect(ChatGroupSpeakerPick.parse('a and b', candidates), isNull);
      expect(ChatGroupSpeakerPick.parse('x' * 2048, candidates), isNull);
    },
  );
}
