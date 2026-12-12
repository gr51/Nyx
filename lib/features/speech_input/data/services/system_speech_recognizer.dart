// 以 speech_to_text 接入 Android 系统语音识别服务，把插件回调与错误码映射为语音输入领域接口。
import 'package:flutter/services.dart' show PlatformException;
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../domain/services/speech_recognizer.dart';

/// 插件为进程内单例，状态与错误监听只能在初始化时注册一次，因此由本类转发给当前会话。
final class SystemSpeechRecognizer implements SpeechRecognizer {
  SystemSpeechRecognizer({SpeechToText? speech})
    : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  SpeechSessionCallbacks? _session;
  bool _ready = false;

  @override
  Future<void> prepare() async {
    if (_ready) return;
    final bool granted;
    try {
      granted = await _speech.initialize(
        onError: _onError,
        onStatus: _onStatus,
        options: [SpeechToText.androidNoBluetooth],
      );
    } on PlatformException {
      // 插件以 recognizerNotAvailable 等错误码报告设备缺少识别服务。
      throw const SpeechInputException(SpeechInputFailure.unavailable);
    }
    if (!granted) {
      throw const SpeechInputException(SpeechInputFailure.permissionDenied);
    }
    _ready = true;
  }

  @override
  Future<void> start(SpeechSessionCallbacks callbacks) async {
    if (!_ready) {
      throw const SpeechInputException(SpeechInputFailure.unavailable);
    }
    _session = callbacks;
    try {
      await _speech.listen(
        onResult: _onResult,
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          autoPunctuation: true,
        ),
      );
    } on Exception {
      _session = null;
      throw const SpeechInputException(SpeechInputFailure.failed);
    }
  }

  @override
  Future<void> stop() async {
    if (!_ready) return;
    await _speech.stop();
  }

  @override
  Future<void> cancel() async {
    _session = null;
    if (!_ready) return;
    await _speech.cancel();
  }

  @override
  Future<void> dispose() => cancel();

  void _onResult(SpeechRecognitionResult result) {
    _session?.onResult(result.recognizedWords, result.finalResult);
  }

  void _onStatus(String status) {
    if (status != SpeechToText.doneStatus) return;
    final session = _session;
    _session = null;
    session?.onDone();
  }

  void _onError(SpeechRecognitionError error) {
    final session = _session;
    _session = null;
    session?.onError(_failureOf(error.errorMsg));
  }

  static SpeechInputFailure _failureOf(String code) => switch (code) {
    'error_permission' => SpeechInputFailure.permissionDenied,
    'error_network' ||
    'error_network_timeout' ||
    'error_server' ||
    'error_server_disconnected' => SpeechInputFailure.network,
    'error_busy' || 'error_too_many_requests' => SpeechInputFailure.busy,
    'error_no_match' || 'error_speech_timeout' => SpeechInputFailure.noSpeech,
    'error_language_not_supported' ||
    'error_language_unavailable' => SpeechInputFailure.unavailable,
    _ => SpeechInputFailure.failed,
  };
}
