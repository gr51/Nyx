// 管理聊天的草稿去重广播、流式刷新节流与插件静默写入时的延后视图流缓存。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models/chat_message_stream.dart';
import '../../domain/services/plugin_conversation_mutation.dart';

final class ChatDraftChanges implements ValueListenable<String> {
  final _notifier = ValueNotifier<String>('');

  @override
  String get value => _notifier.value;

  void publish(String draft) {
    // ValueNotifier 按字符串值去重，保存、推理和资源刷新不会唤醒输入控制器。
    _notifier.value = draft;
  }

  @override
  void addListener(VoidCallback listener) => _notifier.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _notifier.removeListener(listener);

  void dispose() => _notifier.dispose();
}

/// 流式增量按固定帧间隔合并刷新，避免每个 token 触发全量变量同步与摘要调度造成掉帧。
final class ChatStreamingNotifyThrottle {
  ChatStreamingNotifyThrottle({
    required this.onEmit,
    required this.isDisposed,
    this.interval = const Duration(milliseconds: 50),
  });

  final VoidCallback onEmit;
  final bool Function() isDisposed;
  final Duration interval;

  Timer? _timer;
  bool _pending = false;

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pending = false;
  }

  void schedule() {
    if (isDisposed()) return;
    if (_timer != null) {
      _pending = true;
      return;
    }
    onEmit();
    _timer = Timer(interval, () {
      _timer = null;
      if (isDisposed()) return;
      if (_pending) {
        _pending = false;
        schedule();
      }
    });
  }
}

final class ChatDeferredPresentationStore {
  final _streams = <String, ChatMessageStream>{};
  final _sandboxProjectionHeld = <String>{};

  ChatMessageStream? streamFor(String? sessionId) =>
      sessionId == null ? null : _streams[sessionId];

  bool isSandboxProjectionHeld(String? sessionId) =>
      sessionId != null && _sandboxProjectionHeld.contains(sessionId);

  void record(
    String sessionId,
    ChatMessageStream before,
    PluginConversationPlan plan,
  ) {
    if (plan.suppressesUiRefresh) {
      _streams.putIfAbsent(sessionId, () => before);
      _sandboxProjectionHeld.add(sessionId);
      return;
    }
    if (plan.isMessageChange) {
      clear(sessionId);
    }
  }

  void clear(String? sessionId) {
    if (sessionId == null) return;
    _streams.remove(sessionId);
    _sandboxProjectionHeld.remove(sessionId);
  }

  void clearAll() {
    _streams.clear();
    _sandboxProjectionHeld.clear();
  }
}
