// 验证中性回复变量释放契约、候选隔离、编辑范围迁移及核心源码边界。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _owner = 'test-neutral-reply-release';

void main() {
  tearDown(() => ReplyVariableProjection.uninstall(_owner));

  test(
    'core source has no compatibility-specific variable semantics or imports',
    () {
      final forbidden = RegExp(
        r'mvu|stat_data|UpdateVariable|features/(?:tavern_helper_plugin|tavern_compat_plugin)/',
        caseSensitive: false,
      );
      for (final directory in [
        'lib/core',
        'lib/domain',
        'lib/features/stories/domain',
      ]) {
        final sources = Directory(directory)
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'));
        expect(sources, isNotEmpty, reason: directory);
        for (final file in sources) {
          expect(
            forbidden.hasMatch(file.readAsStringSync()),
            isFalse,
            reason: file.path,
          );
        }
      }
    },
  );

  test(
    'an arbitrary plugin validates and projects neutral release metadata',
    () {
      final session = _session();
      final projector = _LiteralProjector();
      _install(session, projector);
      session.releaseReplyVariables(session.turns.single, prefix: 'head:');
      expect(projector.accepted, [(start: 5, end: 10)]);
      expect(session.turns.single.replies.single.variableReleaseRanges, [
        (start: 5, end: 10),
      ]);
      expect(session.projectedChatVariables()['segments'], ['first']);
      expect(session.messageStream.chatVariables, isEmpty);
    },
  );

  test('no plugin or rejected validation leaves a reply unreleased', () {
    final session = _session();
    session.releaseReplyVariables(session.turns.single, prefix: '');
    expect(session.turns.single.replies.single.variableReleaseRanges, isEmpty);
    expect(session.projectedChatVariables(), isEmpty);
    _install(session, _LiteralProjector(accept: false));
    session.releaseReplyVariables(session.turns.single, prefix: '');
    expect(session.turns.single.replies.single.variableReleaseRanges, isEmpty);
  });

  test('release applies only to the selected candidate and preserves other candidates', () {
    final session = _session(
      replies: const [
        ChatReply(text: 'first', status: ChatTurnStatus.complete),
        ChatReply(text: 'second', status: ChatTurnStatus.complete),
      ],
    );
    _install(session, _LiteralProjector());
    final first = session.turns.single;
    session.updateTurn('turn-1', (turn) => turn.selectReply(1));
    session.releaseReplyVariables(first, prefix: '');
    expect(
      session.turns.single.replies.every(
        (reply) => reply.variableReleaseRanges.isEmpty,
      ),
      isTrue,
    );
    session.releaseReplyVariables(session.turns.single, prefix: '');
    expect(session.turns.single.replies[0].variableReleaseRanges, isEmpty);
    expect(session.projectedChatVariables()['segments'], ['second']);
    session.updateTurn('turn-1', (turn) => turn.selectReply(0));
    session.releaseReplyVariables(session.turns.single, prefix: '');
    expect(session.projectedChatVariables()['segments'], ['first']);
    expect(session.turns.single.replies[1].variableReleaseRanges, [
      (start: 0, end: 6),
    ]);
  });

  test('continuation releases only its successful suffix and disabling preserves metadata', () {
    final session = _session();
    _install(session, _LiteralProjector());
    session.releaseReplyVariables(session.turns.single, prefix: '');
    session.updateTurn(
      'turn-1',
      (turn) => turn.withReply(
        text: '${turn.assistantText}tail',
        status: ChatTurnStatus.stopped,
      ),
    );
    session.releaseReplyVariables(session.turns.single, prefix: 'head:first');
    expect(session.turns.single.replies.single.variableReleaseRanges, [
      (start: 0, end: 10),
    ]);
    session.updateTurn(
      'turn-1',
      (turn) => turn.withReply(
        text: turn.assistantText,
        status: ChatTurnStatus.complete,
      ),
    );
    session.releaseReplyVariables(session.turns.single, prefix: 'head:first');
    expect(session.projectedChatVariables()['segments'], [
      'head:first',
      'tail',
    ]);
    final savedRanges =
        session.turns.single.replies.single.variableReleaseRanges;
    ReplyVariableProjection.uninstall(_owner);
    expect(session.projectedChatVariables(), isEmpty);
    expect(
      session.turns.single.replies.single.variableReleaseRanges,
      savedRanges,
    );
    _install(session, _LiteralProjector());
    expect(session.projectedChatVariables()['segments'], [
      'head:first',
      'tail',
    ]);
  });

  test('text edits migrate retained ranges and revoke crossed boundaries', () {
    const reply = ChatReply(
      text: 'AAitemZZ',
      status: ChatTurnStatus.complete,
      variableReleaseRanges: [(start: 2, end: 6)],
    );
    expect(reply.withEditedText('QAAitemZZ').variableReleaseRanges, [
      (start: 3, end: 7),
    ]);
    expect(reply.withEditedText('AAitXemZZ').variableReleaseRanges, [
      (start: 2, end: 7),
    ]);
    expect(reply.withEditedText('AAitemsZZ').variableReleaseRanges, [
      (start: 2, end: 6),
    ]);
    expect(reply.withEditedText('AAitZZ').variableReleaseRanges, [
      (start: 2, end: 4),
    ]);
    expect(reply.withEditedText('AnewZZ').variableReleaseRanges, isEmpty);
    expect(
      reply.withText('').variableReleaseRanges,
      reply.variableReleaseRanges,
    );
    expect(
      reply.withVariableReleaseRanges(const []).variableReleaseRanges,
      isEmpty,
    );
  });
}

ChatSession _session({
  List<ChatReply> replies = const [
    ChatReply(text: 'head:first', status: ChatTurnStatus.complete),
  ],
}) => ChatSession.fromSnapshot(
  storageSnapshot(
    turns: [
      ChatTurn.withReplies(
        id: 'turn-1',
        userText: 'question',
        replies: replies,
      ),
    ],
  ),
);

void _install(ChatSession session, _LiteralProjector projector) =>
    ReplyVariableProjection.install(
      owner: _owner,
      sessionId: session.id,
      create: () => projector,
      strip: (text) => text,
    );

final class _LiteralProjector implements ReplyVariableProjector {
  _LiteralProjector({this.accept = true});
  final bool accept;
  final accepted = <ReplyVariableReleaseRange>[];

  @override
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  }) {
    accepted.add(range);
    return accept;
  }

  @override
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  }) => {
    ...base,
    'segments': [
      for (final turn in turns.take(endBefore ?? turns.length))
        for (final range
            in turn.replies[turn.selectedReply].variableReleaseRanges)
          turn.assistantText.substring(range.start, range.end),
    ],
  };
}
