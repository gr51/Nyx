// 按消息顺序调度朗读：切分长文本、逐段交给语音引擎，并发布当前朗读消息与失败原因。
import 'dart:async';

import 'chat_tts_narration.dart';

/// 平台语音引擎。[speak] 在本段读完或被 [stop] 打断后完成，失败时抛出
/// [ChatSpeechException]。
abstract interface class ChatSpeechEngine {
  Future<void> speak(String text);
  Future<void> stop();

  /// 引擎单次可接受的最大字符数；未知时返回 null。
  Future<int?> maxInputLength();
  Future<void> dispose();
}

final class ChatSpeechException implements Exception {
  const ChatSpeechException(this.message);

  /// 面向用户的一行原因。
  final String message;

  @override
  String toString() => message;
}

/// 一条待朗读消息；[key] 用于界面标出正在朗读的消息。
typedef ChatSpeechItem = ({Object key, String text});

/// [speakingKey] 为当前朗读的消息；[error] 仅在刚发生失败的那次通知中出现。
final class ChatSpeechState {
  const ChatSpeechState({this.speakingKey, this.error});

  static const idle = ChatSpeechState();

  final Object? speakingKey;
  final String? error;

  bool get speaking => speakingKey != null;
}

final class ChatTtsService {
  ChatTtsService(this._engine);

  /// 系统 TTS 的单次输入上限常在 4000 左右；取更小值留出余量。
  static const _chunkLimit = 3000;
  static const _unavailable = '系统朗读不可用，请检查系统文字转语音设置';

  final ChatSpeechEngine _engine;
  final _changes = StreamController<ChatSpeechState>.broadcast(sync: true);
  ChatSpeechState _state = ChatSpeechState.idle;
  int _run = 0;
  bool _disposed = false;

  ChatSpeechState get state => _state;
  Stream<ChatSpeechState> get changes => _changes.stream;

  /// 停掉正在进行的朗读，再依次朗读 [items]；空文本跳过。
  Future<void> speak(List<ChatSpeechItem> items) async {
    if (_disposed) return;
    final run = ++_run;
    final queue = [
      for (final item in items)
        if (item.text.trim().isNotEmpty) item,
    ];
    if (queue.isEmpty) {
      _emit(ChatSpeechState.idle);
      return;
    }
    _emit(ChatSpeechState(speakingKey: queue.first.key));
    try {
      await _engine.stop();
      final limit = await _limit();
      for (final item in queue) {
        if (run != _run) return;
        _emit(ChatSpeechState(speakingKey: item.key));
        for (final chunk in splitNarration(item.text, limit: limit)) {
          if (run != _run) return;
          await _engine.speak(chunk);
        }
      }
    } on ChatSpeechException catch (error) {
      if (run == _run) _fail(error.message);
      return;
    } catch (_) {
      if (run == _run) _fail(_unavailable);
      return;
    }
    if (run == _run) _emit(ChatSpeechState.idle);
  }

  Future<void> stop() async {
    if (_disposed) return;
    _run++;
    _emit(ChatSpeechState.idle);
    try {
      await _engine.stop();
    } catch (_) {
      // 停止失败时引擎已无可停的朗读，界面已回到空闲。
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _run++;
    await _changes.close();
    try {
      await _engine.stop();
      await _engine.dispose();
    } catch (_) {
      // 页面已离开，没有可展示失败的位置。
    }
  }

  Future<int> _limit() async {
    try {
      final max = await _engine.maxInputLength();
      if (max != null && max > 0 && max < _chunkLimit) return max;
    } catch (_) {
      // 读不到上限时沿用默认切分长度。
    }
    return _chunkLimit;
  }

  void _fail(String message) {
    _run++;
    _emit(ChatSpeechState(error: message));
    unawaited(_engine.stop().catchError((Object _) {}));
  }

  void _emit(ChatSpeechState next) {
    _state = next.error == null ? next : ChatSpeechState.idle;
    if (!_disposed) _changes.add(next);
  }
}
