// 定义具有稳定身份的回合及有界替代回复，向现有调用者投影选中回复。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'chat_failure.dart';
import 'chat_message_visibility.dart';
import 'chat_reply.dart';
import 'chat_resource_pin.dart';
import 'chat_routing.dart';

export 'chat_reply.dart' show ChatTurnStatus;

final class ChatTurn {
  const ChatTurn({
    required this.id,
    required this.userText,
    this._assistantText = '',
    this._status = ChatTurnStatus.generating,
    this._failure,
    this._routing,
    this._resourcePins,
    this._sampling,
    this.userVisibility = ChatMessageVisibility.visible,
    this.assistantVisibility = ChatMessageVisibility.visible,
  }) : _replies = null,
       selectedReply = 0;

  ChatTurn.withReplies({
    required this.id,
    required this.userText,
    required List<ChatReply> replies,
    this.selectedReply = 0,
    this.userVisibility = ChatMessageVisibility.visible,
    this.assistantVisibility = ChatMessageVisibility.visible,
  }) : _replies = List.unmodifiable(replies),
       _assistantText = '',
       _status = ChatTurnStatus.generating,
       _failure = null,
       _routing = null,
       _resourcePins = null,
       _sampling = null {
    if (replies.isEmpty ||
        replies.length > maxReplies ||
        selectedReply < 0 ||
        selectedReply >= replies.length ||
        (assistantVisibility == ChatMessageVisibility.deleted &&
            (replies.length != 1 ||
                replies.single.text.isNotEmpty ||
                replies.single.mvuRanges.isNotEmpty))) {
      throw ArgumentError('Invalid reply selection');
    }
  }

  static const maxReplies = 16;

  final String id;
  final String userText;
  // Keep the original const constructor usable by single-reply callers.
  final String _assistantText;
  final ChatTurnStatus _status;
  final ChatFailureKind? _failure;
  final ChatTurnRouting? _routing;
  final List<ChatResourcePin>? _resourcePins;
  final SamplingParameters? _sampling;
  final List<ChatReply>? _replies;
  final int selectedReply;

  List<ChatReply> get replies => _replies ?? List.unmodifiable([
    ChatReply(
      text: _assistantText,
      status: _status,
      failure: _failure,
      routing: _routing,
      resourcePins: _resourcePins,
      sampling: _sampling,
    ),
  ]);

  String get assistantText => _replies?[selectedReply].text ?? _assistantText;
  ChatTurnStatus get status => _replies?[selectedReply].status ?? _status;
  ChatFailureKind? get failure =>
      _replies == null ? _failure : _replies[selectedReply].failure;
  ChatTurnRouting? get routing =>
      _replies == null ? _routing : _replies[selectedReply].routing;
  List<ChatResourcePin>? get resourcePins =>
      _replies == null ? _resourcePins : _replies[selectedReply].resourcePins;
  SamplingParameters? get sampling =>
      _replies == null ? _sampling : _replies[selectedReply].sampling;
  final ChatMessageVisibility userVisibility;
  final ChatMessageVisibility assistantVisibility;

  ChatTurn withVisibility({
    ChatMessageVisibility? user,
    ChatMessageVisibility? assistant,
  }) => ChatTurn.withReplies(
    id: id,
    userText: user == ChatMessageVisibility.deleted ? '' : userText,
    replies: assistant == ChatMessageVisibility.deleted
        ? [replies[selectedReply].withText('').withMvuRanges(const [])]
        : replies,
    selectedReply: assistant == ChatMessageVisibility.deleted ? 0 : selectedReply,
    userVisibility: user ?? userVisibility,
    assistantVisibility: assistant ?? assistantVisibility,
  );

  ChatTurn withText({String? userText, String? assistantText}) =>
      ChatTurn.withReplies(
    id: id,
    userText: userVisibility == ChatMessageVisibility.deleted
        ? ''
        : userText ?? this.userText,
    replies: [
      for (final (index, reply) in replies.indexed)
        if (index == selectedReply && assistantText != null)
          reply.withText(
            assistantVisibility == ChatMessageVisibility.deleted
                ? ''
                : assistantText,
          )
        else
          reply,
    ],
    selectedReply: selectedReply,
    userVisibility: userVisibility,
    assistantVisibility: assistantVisibility,
  );

  ChatTurn withRouting(ChatTurnRouting? value) =>
      replaceReply(replies[selectedReply].withRouting(value));

  ChatTurn withReply({
    required String text,
    required ChatTurnStatus status,
    ChatFailureKind? failure,
  }) => replaceReply(
    replies[selectedReply].withReply(
      text: assistantVisibility == ChatMessageVisibility.deleted ? '' : text,
      status: status,
      failure: failure,
    ),
  );

  ChatTurn selectReply(int index) => _withReplies(replies, index);

  ChatTurn appendReply(ChatReply reply) =>
      _withReplies([...replies, reply], replies.length);

  ChatTurn replaceReply(ChatReply reply, [int? index]) {
    final position = index ?? selectedReply;
    final updated = [...replies];
    updated[position] = reply;
    return _withReplies(updated, selectedReply);
  }

  ChatTurn deleteReply() {
    final remaining = [...replies]..removeAt(selectedReply);
    return _withReplies(
      remaining,
      selectedReply < remaining.length ? selectedReply : remaining.length - 1,
    );
  }

  ChatTurn _withReplies(List<ChatReply> value, int selected) =>
      ChatTurn.withReplies(
    id: id,
    userText: userText,
    replies: value,
    selectedReply: selected,
    userVisibility: userVisibility,
    assistantVisibility: assistantVisibility,
  );

  @override
  String toString() => 'ChatTurn($id, ${status.name}, <redacted>)';
}
