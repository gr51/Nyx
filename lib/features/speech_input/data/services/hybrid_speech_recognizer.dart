// 混合语音识别引擎：已启用本地离线模型包时优先使用 sherpa-onnx，否则回退到系统识别服务。
import '../../domain/services/speech_recognizer.dart';
import 'offline_speech_model_store.dart';
import 'sherpa_speech_recognizer.dart';
import 'system_speech_recognizer.dart';

final class HybridSpeechRecognizer implements SpeechRecognizer {
  HybridSpeechRecognizer({
    OfflineSpeechModelStore? store,
    SpeechRecognizer? offline,
    SpeechRecognizer? system,
  }) : _store = store ?? OfflineSpeechModelStore.instance,
       _offline = offline ?? SherpaSpeechRecognizer(store: store),
       _system = system ?? SystemSpeechRecognizer();

  final OfflineSpeechModelStore _store;
  final SpeechRecognizer _offline;
  final SpeechRecognizer _system;

  SpeechRecognizer? _active;

  @override
  Future<void> prepare() async {
    if (!_store.loaded) {
      await _store.refresh();
    }
    if (_store.activeModel != null) {
      _active = _offline;
      await _offline.prepare();
      return;
    }
    _active = _system;
    try {
      await _system.prepare();
    } on SpeechInputException catch (error) {
      if (error.failure == SpeechInputFailure.unavailable) {
        // 无系统语音识别服务且未安装离线语音包时，引导用户前往设置按需安装。
        throw const SpeechInputException(SpeechInputFailure.modelMissing);
      }
      rethrow;
    }
  }

  @override
  Future<void> start(SpeechSessionCallbacks callbacks) {
    final active = _active;
    if (active == null) {
      throw const SpeechInputException(SpeechInputFailure.failed);
    }
    return active.start(callbacks);
  }

  @override
  Future<void> stop() async {
    await _active?.stop();
  }

  @override
  Future<void> cancel() async {
    await _active?.cancel();
  }

  @override
  Future<void> dispose() async {
    await _offline.dispose();
    await _system.dispose();
  }
}
