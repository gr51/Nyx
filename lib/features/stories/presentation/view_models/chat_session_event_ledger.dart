// 记录各会话的回合落盘、回复完成、编辑、删除、取消、重生成事件序号及重试横幅关闭状态。
typedef ChatEditedMessageEvent = ({
  int serial,
  String? messageId,
  String? turnId,
  String part,
});

typedef ChatDeletedMessageEvent = ({
  int serial,
  String? messageId,
  String? turnId,
  String part,
  int count,
});

typedef ChatCancelledGenerationEvent = ({int serial, String? turnId});

typedef ChatRegeneratedReplyEvent = ({
  int serial,
  String? turnId,
  int swipeIndex,
});

final class ChatSessionEventLedger {
  final Map<String, int> _turnEventSerialBySession = {};
  final Map<String, String?> _turnEventIdBySession = {};
  final Map<String, int> _completedReplySerialBySession = {};
  final Map<String, String?> _completedReplyTurnIdBySession = {};
  final Map<String, bool> _completedReplyWasRecoveredBySession = {};
  final Map<String, ChatEditedMessageEvent> _editedMessageEventBySession = {};
  final Map<String, ChatDeletedMessageEvent> _deletedMessageEventBySession = {};
  final Map<String, ChatCancelledGenerationEvent>
  _cancelledGenerationEventBySession = {};
  final Map<String, ChatRegeneratedReplyEvent>
  _regeneratedReplyEventBySession = {};
  final Map<String, String> _dismissedRetryTurnBySession = {};

  int acceptedTurnSerial(String? sessionId) =>
      sessionId == null ? 0 : (_turnEventSerialBySession[sessionId] ?? 0);

  String? acceptedTurnId(String? sessionId) =>
      sessionId == null ? null : _turnEventIdBySession[sessionId];

  int completedReplySerial(String? sessionId) =>
      sessionId == null ? 0 : (_completedReplySerialBySession[sessionId] ?? 0);

  String? completedReplyTurnId(String? sessionId) =>
      sessionId == null ? null : _completedReplyTurnIdBySession[sessionId];

  bool completedReplyWasRecovered(String? sessionId) =>
      sessionId != null &&
      (_completedReplyWasRecoveredBySession[sessionId] ?? false);

  ChatEditedMessageEvent? editedMessageEvent(String? sessionId) =>
      sessionId == null ? null : _editedMessageEventBySession[sessionId];

  ChatDeletedMessageEvent? deletedMessageEvent(String? sessionId) =>
      sessionId == null ? null : _deletedMessageEventBySession[sessionId];

  ChatCancelledGenerationEvent? cancelledGenerationEvent(String? sessionId) =>
      sessionId == null ? null : _cancelledGenerationEventBySession[sessionId];

  ChatRegeneratedReplyEvent? regeneratedReplyEvent(String? sessionId) =>
      sessionId == null ? null : _regeneratedReplyEventBySession[sessionId];

  bool isRetryDismissed(String sessionId, String turnId) =>
      _dismissedRetryTurnBySession[sessionId] == turnId;

  bool dismissRetryTurn(String sessionId, String turnId) {
    if (_dismissedRetryTurnBySession[sessionId] == turnId) return false;
    _dismissedRetryTurnBySession[sessionId] = turnId;
    return true;
  }

  void clearDismissedRetry(String sessionId) {
    _dismissedRetryTurnBySession.remove(sessionId);
  }

  void recordAcceptedTurn(String sessionId, String? turnId) {
    _turnEventIdBySession[sessionId] = turnId;
    _turnEventSerialBySession.update(
      sessionId,
      (serial) => serial + 1,
      ifAbsent: () => 1,
    );
  }

  void recordCompletedReply(
    String sessionId,
    String turnId, {
    bool recovered = false,
  }) {
    _completedReplyTurnIdBySession[sessionId] = turnId;
    _completedReplyWasRecoveredBySession[sessionId] = recovered;
    _completedReplySerialBySession.update(
      sessionId,
      (serial) => serial + 1,
      ifAbsent: () => 1,
    );
  }

  void recordMessageEdited(
    String sessionId, {
    String? messageId,
    String? turnId,
    required String part,
  }) {
    final next = (_editedMessageEventBySession[sessionId]?.serial ?? 0) + 1;
    _editedMessageEventBySession[sessionId] = (
      serial: next,
      messageId: messageId,
      turnId: turnId,
      part: part,
    );
  }

  void recordMessageDeleted(
    String sessionId, {
    String? messageId,
    String? turnId,
    required String part,
    int count = 1,
  }) {
    final next = (_deletedMessageEventBySession[sessionId]?.serial ?? 0) + 1;
    _deletedMessageEventBySession[sessionId] = (
      serial: next,
      messageId: messageId,
      turnId: turnId,
      part: part,
      count: count,
    );
  }

  void recordGenerationCancelled(String sessionId, {String? turnId}) {
    final next =
        (_cancelledGenerationEventBySession[sessionId]?.serial ?? 0) + 1;
    _cancelledGenerationEventBySession[sessionId] = (
      serial: next,
      turnId: turnId,
    );
  }

  void recordReplyRegenerated(
    String sessionId, {
    String? turnId,
    required int swipeIndex,
  }) {
    final next = (_regeneratedReplyEventBySession[sessionId]?.serial ?? 0) + 1;
    _regeneratedReplyEventBySession[sessionId] = (
      serial: next,
      turnId: turnId,
      swipeIndex: swipeIndex,
    );
  }

  void removeSession(String sessionId) {
    _turnEventSerialBySession.remove(sessionId);
    _turnEventIdBySession.remove(sessionId);
    _completedReplySerialBySession.remove(sessionId);
    _completedReplyTurnIdBySession.remove(sessionId);
    _completedReplyWasRecoveredBySession.remove(sessionId);
    _editedMessageEventBySession.remove(sessionId);
    _deletedMessageEventBySession.remove(sessionId);
    _cancelledGenerationEventBySession.remove(sessionId);
    _regeneratedReplyEventBySession.remove(sessionId);
    _dismissedRetryTurnBySession.remove(sessionId);
  }
}
