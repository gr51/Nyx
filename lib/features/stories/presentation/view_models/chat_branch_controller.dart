// 校验分支目标并从同一会话快照创建副本，交由会话所有者持久化和发布。
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/services/chat_session_fork.dart';
import 'chat_message_target.dart';
import 'chat_session_settings_token.dart';

typedef ChatBranchAdmission = Future<bool> Function(
  ChatSessionSettingsToken token,
  ChatSessionSnapshot snapshot, {
  required int expectedRevision,
});

final class ChatBranchController {
  const ChatBranchController({
    required ChatSession? Function() currentSession,
    required bool Function(ChatMessageTarget) isMessageCurrent,
    required String Function(String) nextId,
    required ChatBranchAdmission accept,
  }) : _currentSession = currentSession,
       _isMessageCurrent = isMessageCurrent,
       _nextId = nextId,
       _accept = accept;

  final ChatSession? Function() _currentSession;
  final bool Function(ChatMessageTarget) _isMessageCurrent;
  final String Function(String) _nextId;
  final ChatBranchAdmission _accept;

  bool canForkMessage(ChatMessageTarget target) {
    final tail = _captureTail(target);
    return tail != null &&
        canForkTail(
          tail.source,
          tail.turnId,
          assistantMessageId: tail.assistantMessageId,
          swipeId: tail.swipeId,
        );
  }

  Future<bool> forkMessage(ChatMessageTarget target) async {
    final tail = _captureTail(target);
    if (tail == null) return false;
    final fork = forkChatSession(
      tail.source,
      turnId: tail.turnId,
      assistantMessageId: tail.assistantMessageId,
      swipeId: tail.swipeId,
      nextId: _nextId,
      now: DateTime.now(),
    );
    if (fork == null) return false;
    return _accept(
      target.session,
      fork,
      expectedRevision: tail.source.revision,
    );
  }

  ({
    ChatSessionSnapshot source,
    String turnId,
    String assistantMessageId,
    int swipeId,
  })?
  _captureTail(ChatMessageTarget target) {
    final turn = target.turn;
    if (target.part != ChatMessagePart.assistant || turn == null) return null;
    final session = _currentSession();
    // 相同正文可以属于不同候选，仍须验证菜单捕获的回合对象。
    if (session == null ||
        !identical(session.turns.lastOrNull, turn) ||
        !_isMessageCurrent(target)) {
      return null;
    }
    final source = session.snapshot();
    final link = source.messageStream.turnLinks.lastOrNull;
    if (link == null || link.state.id != turn.id) return null;
    return (
      source: source,
      turnId: turn.id,
      assistantMessageId: link.assistantMessageId,
      swipeId: turn.selectedReply,
    );
  }
}
