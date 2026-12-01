// 把朗读服务的状态桥接为界面通知，供消息菜单、停止按钮和失败提示读取。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/services/chat_tts_service.dart';

class ChatSpeechController extends ChangeNotifier {
  ChatSpeechController(this._service, {this.onError}) {
    _subscription = _service.changes.listen((state) {
      if (state.error case final message?) onError?.call(message);
      notifyListeners();
    });
  }

  final ChatTtsService _service;
  final void Function(String message)? onError;
  late final StreamSubscription<ChatSpeechState> _subscription;

  Object? get speakingKey => _service.state.speakingKey;
  void speak(List<ChatSpeechItem> items) => unawaited(_service.speak(items));
  void stop() => unawaited(_service.stop());

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    unawaited(_service.dispose());
    super.dispose();
  }
}
