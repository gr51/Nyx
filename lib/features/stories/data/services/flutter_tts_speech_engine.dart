// 以 flutter_tts 接入 Android 系统文字转语音，音色、语速与引擎沿用系统设置。
import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

import '../../domain/services/chat_tts_service.dart';

/// 首次调用时才创建插件实例；每段朗读在系统回调读完、出错或被停止时结束。
final class FlutterTtsSpeechEngine implements ChatSpeechEngine {
  /// 引擎初始化失败时插件会无限挂起请求，超时后按不可用处理。
  static const _queueTimeout = Duration(seconds: 10);
  static const _unavailable = ChatSpeechException('系统朗读不可用，请检查系统文字转语音设置');
  static const _failed = ChatSpeechException('朗读失败，请检查系统文字转语音设置');

  FlutterTts? _tts;
  Completer<void>? _current;

  /// 自身调用 stop 后，引擎稍后回送的取消属于上一段，不能结束新开始的一段。
  bool _stopping = false;

  FlutterTts get _engine => _tts ??= _create();

  FlutterTts _create() {
    final tts = FlutterTts();
    tts.setCompletionHandler(_finish);
    tts.setErrorHandler((_) => _finish(_failed));
    tts.setStartHandler(() => _stopping = false);
    // 系统或其他应用打断朗读时同样结束当前段。
    tts.setCancelHandler(() {
      if (!_stopping) _finish();
    });
    return tts;
  }

  void _finish([ChatSpeechException? error]) {
    final current = _current;
    _current = null;
    if (current == null || current.isCompleted) return;
    if (error == null) {
      current.complete();
    } else {
      current.completeError(error);
    }
  }

  @override
  Future<void> speak(String text) async {
    _finish();
    final done = Completer<void>();
    _current = done;
    final Object? queued;
    try {
      queued = await _engine.speak(text).timeout(_queueTimeout);
    } on TimeoutException {
      _finish(_unavailable);
      return done.future;
    } catch (_) {
      _finish(_unavailable);
      return done.future;
    }
    if (queued != 1) _finish(_unavailable);
    return done.future;
  }

  @override
  Future<void> stop() async {
    _finish();
    final tts = _tts;
    if (tts == null) return;
    _stopping = true;
    try {
      await tts.stop().timeout(_queueTimeout);
    } on TimeoutException {
      // 引擎尚未就绪时没有正在进行的朗读。
    }
  }

  @override
  Future<int?> maxInputLength() =>
      _engine.getMaxSpeechInputLength.timeout(_queueTimeout);

  @override
  Future<void> dispose() async {
    _finish();
    _tts = null;
  }
}
