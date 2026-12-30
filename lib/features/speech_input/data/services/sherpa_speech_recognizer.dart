// 基于 sherpa-onnx + record 的离线语音识别引擎：支持流式 Zipformer 与非流式 SenseVoice 模型。
import 'dart:async';
import 'dart:ffi' show Pointer;
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../domain/models/offline_speech_model.dart';
import '../../domain/services/speech_recognizer.dart';
import 'offline_speech_model_store.dart';

final class SherpaSpeechRecognizer implements SpeechRecognizer {
  SherpaSpeechRecognizer({OfflineSpeechModelStore? store})
    : _store = store ?? OfflineSpeechModelStore.instance;

  static const int _sampleRate = 16000;
  static bool _bindingsInitialized = false;

  final OfflineSpeechModelStore _store;
  final AudioRecorder _recorder = AudioRecorder();

  String? _loadedModelId;
  OfflineSpeechModelSpec? _loadedSpec;
  sherpa.OnlineRecognizer? _onlineRecognizer;
  sherpa.OfflineRecognizer? _offlineRecognizer;

  sherpa.OnlineStream? _onlineStream;
  StreamSubscription<Uint8List>? _audioSub;
  SpeechSessionCallbacks? _callbacks;
  final List<Float32List> _offlineChunks = <Float32List>[];
  String _committedText = '';
  String _lastSentText = '';
  bool _stopping = false;

  static void _ensureBindings() {
    if (_bindingsInitialized) return;
    sherpa.initBindings();
    _bindingsInitialized = true;
  }

  @override
  Future<void> prepare() async {
    if (!_store.loaded) {
      await _store.refresh();
    }
    final spec = _store.activeModel;
    if (spec == null) {
      throw const SpeechInputException(SpeechInputFailure.modelMissing);
    }

    final permitted = await _recorder.hasPermission();
    if (!permitted) {
      throw const SpeechInputException(SpeechInputFailure.permissionDenied);
    }

    try {
      _ensureBindings();
      await _ensureLoaded(spec);
    } catch (error) {
      debugPrint('SherpaSpeechRecognizer prepare failed: $error');
      throw const SpeechInputException(SpeechInputFailure.failed);
    }
  }

  Future<void> _ensureLoaded(OfflineSpeechModelSpec spec) async {
    if (_loadedModelId == spec.id &&
        (_onlineRecognizer != null || _offlineRecognizer != null)) {
      return;
    }
    _disposeEngine();
    final dir = await _store.modelDirectory(spec.id);
    switch (spec.kind) {
      case OfflineSpeechModelKind.streamingZipformer:
        final config = sherpa.OnlineRecognizerConfig(
          feat: const sherpa.FeatureConfig(
            sampleRate: _sampleRate,
            featureDim: 80,
          ),
          model: sherpa.OnlineModelConfig(
            transducer: sherpa.OnlineTransducerModelConfig(
              encoder: '${dir.path}/encoder-epoch-99-avg-1.int8.onnx',
              decoder: '${dir.path}/decoder-epoch-99-avg-1.int8.onnx',
              joiner: '${dir.path}/joiner-epoch-99-avg-1.int8.onnx',
            ),
            tokens: '${dir.path}/tokens.txt',
            numThreads: 2,
            modelType: 'zipformer',
          ),
          enableEndpoint: true,
          rule1MinTrailingSilence: 2.4,
          rule2MinTrailingSilence: 1.2,
          rule3MinUtteranceLength: 20,
        );
        final address = await Isolate.run(() {
          sherpa.initBindings();
          return sherpa.OnlineRecognizer(config).ptr.address;
        });
        _onlineRecognizer = sherpa.OnlineRecognizer.fromPtr(
          ptr: Pointer.fromAddress(address),
          config: config,
        );
      case OfflineSpeechModelKind.offlineSenseVoice:
        final config = sherpa.OfflineRecognizerConfig(
          feat: const sherpa.FeatureConfig(
            sampleRate: _sampleRate,
            featureDim: 80,
          ),
          model: sherpa.OfflineModelConfig(
            senseVoice: sherpa.OfflineSenseVoiceModelConfig(
              model: '${dir.path}/model.int8.onnx',
              language: 'auto',
              useInverseTextNormalization: true,
            ),
            tokens: '${dir.path}/tokens.txt',
            numThreads: 2,
          ),
        );
        _offlineRecognizer = await sherpa.OfflineRecognizer.createAsync(config);
    }
    _loadedModelId = spec.id;
    _loadedSpec = spec;
  }

  @override
  Future<void> start(SpeechSessionCallbacks callbacks) async {
    final spec = _loadedSpec;
    if (spec == null) {
      throw const SpeechInputException(SpeechInputFailure.modelMissing);
    }
    await _cleanupSession();
    _callbacks = callbacks;
    _committedText = '';
    _lastSentText = '';
    _offlineChunks.clear();
    _stopping = false;

    if (spec.kind == OfflineSpeechModelKind.streamingZipformer) {
      final recognizer = _onlineRecognizer;
      if (recognizer == null) {
        throw const SpeechInputException(SpeechInputFailure.failed);
      }
      _onlineStream = recognizer.createStream();
    }

    try {
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
        ),
      );
      _audioSub = stream.listen(
        _onAudioChunk,
        onError: (Object error) {
          debugPrint('SherpaSpeechRecognizer audio stream error: $error');
          final cb = _callbacks;
          _cleanupSession();
          cb?.onError(SpeechInputFailure.failed);
        },
        cancelOnError: true,
      );
    } catch (error) {
      debugPrint('SherpaSpeechRecognizer startStream failed: $error');
      await _cleanupSession();
      throw const SpeechInputException(SpeechInputFailure.busy);
    }
  }

  void _onAudioChunk(Uint8List bytes) {
    if (_stopping || bytes.length < 2) return;
    final samples = _pcm16ToFloat32(bytes);
    final spec = _loadedSpec;
    if (spec == null) return;

    if (spec.kind == OfflineSpeechModelKind.streamingZipformer) {
      final recognizer = _onlineRecognizer;
      final stream = _onlineStream;
      if (recognizer == null || stream == null) return;
      stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      final current = recognizer.getResult(stream).text.trim();
      final combined = _combine(_committedText, current);
      if (combined != _lastSentText) {
        _lastSentText = combined;
        _callbacks?.onResult(combined, false);
      }
      if (recognizer.isEndpoint(stream)) {
        if (current.isNotEmpty) {
          _committedText = combined;
        }
        recognizer.reset(stream);
      }
    } else {
      _offlineChunks.add(samples);
    }
  }

  @override
  Future<void> stop() async {
    if (_stopping) return;
    _stopping = true;
    final callbacks = _callbacks;
    final spec = _loadedSpec;
    await _stopAudio();

    try {
      if (spec?.kind == OfflineSpeechModelKind.streamingZipformer) {
        final recognizer = _onlineRecognizer;
        final stream = _onlineStream;
        var finalText = _committedText;
        if (recognizer != null && stream != null) {
          stream.inputFinished();
          while (recognizer.isReady(stream)) {
            recognizer.decode(stream);
          }
          final tail = recognizer.getResult(stream).text.trim();
          finalText = _combine(_committedText, tail);
        }
        _freeOnlineStream();
        _callbacks = null;
        if (finalText.isNotEmpty) {
          callbacks?.onResult(finalText, true);
        } else {
          callbacks?.onError(SpeechInputFailure.noSpeech);
          return;
        }
        callbacks?.onDone();
      } else if (spec?.kind == OfflineSpeechModelKind.offlineSenseVoice) {
        final recognizer = _offlineRecognizer;
        final merged = _mergeChunks(_offlineChunks);
        _offlineChunks.clear();
        _callbacks = null;
        if (recognizer == null || merged.isEmpty) {
          callbacks?.onError(SpeechInputFailure.noSpeech);
          return;
        }
        final recognizerAddress = recognizer.ptr.address;
        final recognizerConfig = recognizer.config;
        final text = await Isolate.run(() {
          sherpa.initBindings();
          final bgRecognizer = sherpa.OfflineRecognizer.fromPtr(
            ptr: Pointer.fromAddress(recognizerAddress),
            config: recognizerConfig,
          );
          final stream = bgRecognizer.createStream();
          try {
            stream.acceptWaveform(samples: merged, sampleRate: _sampleRate);
            bgRecognizer.decode(stream);
            return bgRecognizer.getResult(stream).text.trim();
          } finally {
            stream.free();
          }
        });
        if (text.isNotEmpty) {
          callbacks?.onResult(text, true);
          callbacks?.onDone();
        } else {
          callbacks?.onError(SpeechInputFailure.noSpeech);
        }
      } else {
        _callbacks = null;
        callbacks?.onDone();
      }
    } catch (error) {
      debugPrint('SherpaSpeechRecognizer stop decode failed: $error');
      _freeOnlineStream();
      _offlineChunks.clear();
      _callbacks = null;
      callbacks?.onError(SpeechInputFailure.failed);
    } finally {
      _stopping = false;
    }
  }

  @override
  Future<void> cancel() async {
    _stopping = true;
    _callbacks = null;
    await _cleanupSession();
    _stopping = false;
  }

  @override
  Future<void> dispose() async {
    await cancel();
    _disposeEngine();
    try {
      await _recorder.dispose();
    } catch (_) {}
  }

  Future<void> _cleanupSession() async {
    await _stopAudio();
    _freeOnlineStream();
    _offlineChunks.clear();
  }

  Future<void> _stopAudio() async {
    final sub = _audioSub;
    _audioSub = null;
    await sub?.cancel();
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
  }

  void _freeOnlineStream() {
    final stream = _onlineStream;
    _onlineStream = null;
    try {
      stream?.free();
    } catch (_) {}
  }

  void _disposeEngine() {
    _freeOnlineStream();
    try {
      _onlineRecognizer?.free();
    } catch (_) {}
    _onlineRecognizer = null;
    try {
      _offlineRecognizer?.free();
    } catch (_) {}
    _offlineRecognizer = null;
    _loadedModelId = null;
    _loadedSpec = null;
  }

  static Float32List _pcm16ToFloat32(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    final view = ByteData.sublistView(bytes);
    final samples = Float32List(sampleCount);
    for (var i = 0; i < sampleCount; i++) {
      samples[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return samples;
  }

  static Float32List _mergeChunks(List<Float32List> chunks) {
    var total = 0;
    for (final chunk in chunks) {
      total += chunk.length;
    }
    if (total == 0) return Float32List(0);
    final merged = Float32List(total);
    var offset = 0;
    for (final chunk in chunks) {
      merged.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return merged;
  }

  static String _combine(String committed, String current) {
    if (committed.isEmpty) return current;
    if (current.isEmpty) return committed;
    return '$committed$current';
  }
}
