// 对外提供当前会话的可撤销只读租约，隐藏可变会话和页面状态实现。
import '../models/chat_session_snapshot.dart';
import '../variables/variable_snapshot.dart';

abstract interface class ChatSessionReadSource {
  void addListener(void Function() listener);
  void removeListener(void Function() listener);
  ChatSessionReadLease? captureReadSession();
}

/// activation 仅比较资源视图身份；流式正文或草稿修改无需重建宿主。
final class ChatSessionReadLease {
  ChatSessionReadLease({
    required this.sessionId,
    required this.activation,
    required bool Function() isCurrent,
    required ChatSessionSnapshot Function() readSession,
    required VariableSnapshot? Function() readVariables,
  }) : _isCurrent = isCurrent,
       _readSession = readSession,
       _readVariables = readVariables;

  final String sessionId;
  final Object activation;
  final bool Function() _isCurrent;
  final ChatSessionSnapshot Function() _readSession;
  final VariableSnapshot? Function() _readVariables;

  bool get isCurrent => _isCurrent();
  ChatSessionSnapshot? readSession() => isCurrent ? _readSession() : null;
  VariableSnapshot? readVariables() => isCurrent ? _readVariables() : null;
}
