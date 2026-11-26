// 验证替代回复的不可变选择、局部修改、数量边界与删除墓碑。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

void main() {
  test('original const constructor remains a single reply projection', () {
    const turn = ChatTurn(id: 'turn-a', userText: 'question', assistantText: 'answer',
      status: ChatTurnStatus.complete);
    expect(turn.replies.single.text, 'answer');
    expect(turn.selectedReply, 0);
    expect(turn.replies.clear, throwsUnsupportedError);
  });

  test('selected-only edits and routing preserve every other reply', () {
    final first = ChatReply(text: 'first', status: ChatTurnStatus.complete);
    final second = ChatReply(text: 'second', status: ChatTurnStatus.failed,
      failure: ChatFailureKind.timeout, sampling: const SamplingParameters(temperature: 0.4));
    final source = [first, second];
    final turn = ChatTurn.withReplies(id: 'turn-a', userText: 'question',
      replies: source, selectedReply: 1);
    source.clear();
    final edited = turn.withText(assistantText: 'edited').withRouting(null);
    expect(edited.replies.first, same(first));
    expect(edited.assistantText, 'edited');
    expect(edited.failure, ChatFailureKind.timeout);
    expect(edited.sampling, second.sampling);
    final done = edited.withReply(text: 'finished', status: ChatTurnStatus.complete);
    expect(done.failure, isNull);
    expect(done.replies.first, same(first));
    expect(turn.assistantText, 'second');
    expect(done.selectReply(0).assistantText, 'first');
  });

  test('delete uses the same index clamped to the surviving tail', () {
    final turn = ChatTurn.withReplies(id: 'turn-a', userText: 'question', replies: [
      for (final text in ['one', 'two', 'three']) ChatReply(text: text, status: ChatTurnStatus.complete),
    ]);
    expect(turn.selectReply(1).deleteReply().assistantText, 'three');
    final last = turn.selectReply(2).deleteReply();
    expect(last.selectedReply, 1);
    expect(last.assistantText, 'two');
    expect(turn.appendReply(ChatReply(text: 'four')).selectedReply, 3);
  });

  test('assistant tombstone collapses all variants and retains selected metadata', () {
    final turn = ChatTurn.withReplies(id: 'turn-a', userText: 'question', selectedReply: 1,
      replies: [ChatReply(text: 'secret', status: ChatTurnStatus.complete),
        ChatReply(text: 'partial', status: ChatTurnStatus.failed, failure: ChatFailureKind.request,
          sampling: const SamplingParameters(maxTokens: 40))]);
    final deleted = turn.withVisibility(assistant: ChatMessageVisibility.deleted);
    expect(deleted.replies, hasLength(1));
    expect(deleted.assistantText, isEmpty);
    expect(deleted.failure, ChatFailureKind.request);
    expect(deleted.sampling, turn.sampling);
    expect(deleted.withText(assistantText: 'resurrect').assistantText, isEmpty);
    expect(deleted.toString(), isNot(contains('secret')));
    expect(turn.replies.first.toString(), isNot(contains('secret')));
  });

  test('empty, excessive and invalid selected reply lists fail', () {
    ChatTurn make(List<ChatReply> replies, [int selected = 0]) =>
      ChatTurn.withReplies(id: 'turn-a', userText: 'question', replies: replies, selectedReply: selected);
    expect(() => make([]), throwsArgumentError);
    final replies = List.generate(ChatTurn.maxReplies, (_) => ChatReply(text: 'answer'));
    expect(make(replies).replies, hasLength(16));
    expect(() => make([...replies, ChatReply()]), throwsArgumentError);
    expect(() => make(replies, -1), throwsArgumentError);
    expect(() => make(replies, 16), throwsArgumentError);
  });
}
