// 提供有限轮次的本地合成流式生成，绝不构造 HTTP 请求。
import 'dart:async';

import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';

final class SyntheticChatGenerationRepository
    implements ChatGenerationRepository {
  int _sequence = 0;

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
  }) => _SyntheticChatGeneration(++_sequence, messages);
}

final class _SyntheticChatGeneration implements ChatGeneration {
  _SyntheticChatGeneration(this.sequence, this.messages) {
    _controller = StreamController<ChatGenerationEvent>(onListen: _start);
  }

  final int sequence;
  final List<ChatMessage> messages;
  late final StreamController<ChatGenerationEvent> _controller;
  bool _cancelled = false;
  bool _started = false;

  @override
  Stream<ChatGenerationEvent> get events => _controller.stream;

  void _start() {
    if (_started) return;
    _started = true;
    scheduleMicrotask(() {
      if (_cancelled) return;
      final text = '本地测试回复 $sequence：已收到 ${messages.length} 条合成上下文。';
      _controller
        ..add(ChatTextDelta(text))
        ..add(const ChatCompleted(ChatFinishReason.stop));
      unawaited(_controller.close());
    });
  }

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_controller.isClosed) unawaited(_controller.close());
  }
}
