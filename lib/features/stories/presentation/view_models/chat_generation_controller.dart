// 管理单次生成的取消，使停止同时覆盖传输和异步回复收尾。
import 'dart:async';

import '../../domain/models/chat_generation_event.dart';
import '../../domain/repositories/chat_generation_repository.dart';

final class ChatGenerationController implements ChatGeneration {
  ChatGenerationController(this._transport);

  final ChatGeneration _transport;
  final _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;

  @override
  Stream<ChatGenerationEvent> get events => _transport.events;

  /// 取消时返回 null；收尾工作若无法中断，其迟到结果或错误也不再交付。
  Future<T?> untilCancelled<T extends Object>(Future<T> Function() work) {
    if (isCancelled) return Future<T?>.value(null);
    return Future.any<T?>([
      _cancelled.future.then<T?>((_) => null),
      Future<T>.sync(work),
    ]);
  }

  @override
  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    _transport.cancel();
  }
}
