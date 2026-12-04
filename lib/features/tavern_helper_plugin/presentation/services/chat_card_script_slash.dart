// 将聊天变量前缀与开局用户消息原子提交，再交回会话生成 owner。
part of 'chat_card_script_host.dart';

extension ChatCardScriptSlash on ChatCardScriptHost {
  Future<bool> _sendSlashWithVariables(
    ChatCardSlashSendAndTrigger effect,
    ChatCardScriptRequestContext request,
    ChatMessageRecord source,
  ) async {
    _check(request.isCurrent);
    if (_writing) throw StateError('busy');
    final session = _session!;
    final values = effect.variables;
    if (values == null) throw StateError('invalid');
    final revision = await _serializeWrite<int>(
      session,
      (current) async {
        _check(current);
        if (_writing) throw StateError('busy');
        if (!chat.canSend ||
            session.revision != effect.expectedRevision ||
            !_sourceMatches(request.messageIndex, source)) {
          throw StateError('stale');
        }
        final before = session.messageStream;
        final next = const ChatCardStructuralPlan().create(
          before,
          _newMessages([
            <String, Object?>{'role': 'user', 'message': effect.text},
          ], session),
          insertBefore: before.messages.length,
        );
        _writing = true;
        try {
          final saved = await chat.commitCardScriptStructure(
            next,
            sessionId: session.id,
            expectedRevision: effect.expectedRevision,
            sourceIndex: request.messageIndex,
            sourceId: source.id,
            sourceSwipeId: source.swipeId,
            isCurrent: current,
            chatVariables: values,
          );
          _check(current);
          if (saved != effect.expectedRevision + 1 ||
              session.revision != saved ||
              session.savedRevision != saved ||
              session.saveFailed) {
            throw StateError('save_failed');
          }
          return saved;
        } finally {
          _writing = false;
        }
      },
      isCurrent: request.isCurrent,
      revoked: request.revoked,
    );
    _check(request.isCurrent);
    if (!chat.triggerCardReply(revision)) throw StateError('unavailable');
    return true;
  }
}
