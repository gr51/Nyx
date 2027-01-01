// 监听聊天会话状态变化，发布候选切换/会话事件并驱动回复处理器管线。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginReplyProcessors on ChatNativePluginHost {
  Map<String, ({int index, int count, String? turnId})> _selectedSwipeSnapshot(
    ChatMessageStream stream,
  ) {
    final turnIds = {
      for (final link in stream.turnLinks)
        link.assistantMessageId: link.state.id,
    };
    return {
      for (final message in stream.messages)
        message.id: (
          index: message.swipeId,
          count: message.swipes.length,
          turnId: turnIds[message.id],
        ),
    };
  }

  void _snapshotSelectedSwipes() {
    final stream = model.currentSession!.messageStream;
    if (identical(stream, _observedSwipeStream)) return;
    _observedSwipeStream = stream;
    _selectedSwipes
      ..clear()
      ..addAll(_selectedSwipeSnapshot(stream));
  }

  void _publishSelectedSwipeChanges() {
    // 生成中的候选是临时投影，不能撤回本次请求已经捕获的插件提示。
    if (model.busy) {
      _snapshotSelectedSwipes();
      return;
    }
    final stream = model.currentSession!.messageStream;
    if (identical(stream, _observedSwipeStream)) return;
    final current = _selectedSwipeSnapshot(stream);
    final previous = Map.of(_selectedSwipes);
    // 先更新基线，再发布可能同步触发监听器的事件。
    _observedSwipeStream = stream;
    _selectedSwipes
      ..clear()
      ..addAll(current);
    for (final entry in current.entries) {
      final from = previous[entry.key];
      final to = entry.value;
      if (from == null ||
          (from.index == to.index && from.count <= to.count) ||
          from.turnId != to.turnId) {
        continue;
      }
      eventBus.publish('chat.swipe.changed', sessionId, {
        'messageId': entry.key,
        if (to.turnId != null) 'turnId': to.turnId,
        'fromSwipe': from.index,
        'toSwipe': to.index,
      });
    }
  }

  void _onChatChangedImpl() {
    if (!identical(model.currentSession, _session) ||
        model.sessionId != sessionId) {
      dispose();
      return;
    }
    if (!isCurrent) {
      _snapshotSelectedSwipes();
      return;
    }
    final busy = model.busy;
    final busyChanged = busy != _observedBusy;
    _observedBusy = busy;
    final revision = model.currentSession!.revision;
    // 流式增量会持续推进 session.revision；生成期间合并中间修订，
    // 仅在启停切换与空闲提交时发布 chat.session.changed，避免刷爆插件事件通道。
    if (revision != _observedSessionRevision && (!busy || busyChanged)) {
      _observedSessionRevision = revision;
      eventBus.publish('chat.session.changed', sessionId, {
        'revision': revision,
      });
    }
    final variableRevision = model.variableContentRevision;
    if (variableRevision != _observedVariableContentRevision) {
      _observedVariableContentRevision = variableRevision;
      eventBus.publish('variables.changed', sessionId, {
        'revision': variableRevision,
      });
    }
    _publishSelectedSwipeChanges();
    final accepted = model.acceptedTurnSerial;
    final acceptedId = model.acceptedTurnId;
    final completed = model.completedReplySerial;
    final completedId = model.completedReplyTurnId;
    if (accepted != _accepted) {
      _accepted = accepted;
      eventBus.publish('chat.message.accepted', sessionId, {
        'serial': accepted,
        'turnId': ?acceptedId,
      });
    }
    if (completed != _completed) {
      _completed = completed;
      if (!model.completedReplyWasRecovered) {
        eventBus.publish('chat.reply.completed', sessionId, {
          'serial': completed,
          'turnId': ?completedId,
        });
        unawaited(_runReplyProcessors(completed, completedId));
      }
    }
    final edited = model.editedMessageEvent;
    if (edited != null && edited.serial != _editedSerial) {
      _editedSerial = edited.serial;
      eventBus.publish('chat.message.edited', sessionId, {
        'serial': edited.serial,
        'part': edited.part,
        if (edited.messageId != null) 'messageId': edited.messageId,
        if (edited.turnId != null) 'turnId': edited.turnId,
      });
    }
    final deleted = model.deletedMessageEvent;
    if (deleted != null && deleted.serial != _deletedSerial) {
      _deletedSerial = deleted.serial;
      eventBus.publish('chat.message.deleted', sessionId, {
        'serial': deleted.serial,
        'part': deleted.part,
        'count': deleted.count,
        if (deleted.messageId != null) 'messageId': deleted.messageId,
        if (deleted.turnId != null) 'turnId': deleted.turnId,
      });
    }
    final cancelled = model.cancelledGenerationEvent;
    if (cancelled != null && cancelled.serial != _cancelledSerial) {
      _cancelledSerial = cancelled.serial;
      eventBus.publish('chat.generation.cancelled', sessionId, {
        'serial': cancelled.serial,
        if (cancelled.turnId != null) 'turnId': cancelled.turnId,
      });
    }
    final regenerated = model.regeneratedReplyEvent;
    if (regenerated != null && regenerated.serial != _regeneratedSerial) {
      _regeneratedSerial = regenerated.serial;
      eventBus.publish('chat.reply.regenerated', sessionId, {
        'serial': regenerated.serial,
        'swipeIndex': regenerated.swipeIndex,
        if (regenerated.turnId != null) 'turnId': regenerated.turnId,
      });
    }
  }

  /// 回复已保存后依次调用回复处理器；单个处理器失败不影响后续处理器和聊天。
  Future<void> _runReplyProcessors(int serial, String? turnId) async {
    final processors = registry.replyProcessors;
    if (processors.isEmpty) return;
    final stream = model.currentSession!.messageStream;
    final ChatMessageRecord? message;
    if (turnId == null) {
      message = stream.messages
          .where((message) => message.role == ChatMessageRole.assistant)
          .lastOrNull;
    } else {
      final completedLink = stream.turnLinks
          .where((link) => link.state.id == turnId)
          .firstOrNull;
      if (completedLink == null ||
          completedLink.state.status != ChatTurnStatus.complete) {
        return;
      }
      message = stream.messageAt(
        stream.indexOfId(completedLink.assistantMessageId),
      );
      if (message?.role != ChatMessageRole.assistant) return;
    }
    final reply = NyxReplyContext(
      sessionId: sessionId,
      serial: serial,
      turnId: turnId,
      messageId: message?.id,
      text: message?.mes,
    );
    for (final item in processors) {
      if (!isCurrent) return;
      try {
        await item.value.onReply(reply);
      } on Object {
        continue;
      }
    }
  }
}
