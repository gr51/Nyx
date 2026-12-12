// 管理语音输入会话：准备权限、开始与停止识别，并把实时结果插入目标草稿的光标处而不覆盖已有内容。
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../domain/services/speech_recognizer.dart';

enum SpeechInputStatus { idle, preparing, listening }

/// 全应用共用一个识别会话；每次开始时绑定发起方的草稿控制器。
final class SpeechInputController extends ChangeNotifier {
  SpeechInputController(this._recognizer);

  final SpeechRecognizer _recognizer;

  /// 发起本次会话的按钮提供的失败提示入口。
  void Function(SpeechInputFailure failure)? _onFailure;

  SpeechInputStatus _status = SpeechInputStatus.idle;
  SpeechInputStatus get status => _status;

  /// 最近一次准备失败；权限被拒或设备不支持时按钮置灰。
  SpeechInputFailure? _blocked;
  SpeechInputFailure? get blocked => _blocked;

  /// 设备没有识别服务时不可重试；权限被拒后点按会重新请求权限。
  bool get unavailable => _blocked == SpeechInputFailure.unavailable;

  /// 正在接收结果的草稿；停止收音后仍保留到最终结果回送为止。
  TextEditingController? _target;

  /// 正在收音的草稿，决定哪个按钮显示识别中。
  TextEditingController? _listeningTarget;

  /// 本次写入在草稿中的起点与内容；用户中途改动草稿后从新光标续写。
  int _anchor = 0;
  String _inserted = '';

  /// 识别文字中已固定在之前锚点的长度，续写时只取其后的部分。
  int _consumed = 0;
  String _recognized = '';
  int _session = 0;
  bool _disposed = false;

  bool isListeningTo(TextEditingController target) =>
      identical(_listeningTarget, target);

  /// 点按麦克风：未识别时开始，正在为同一草稿识别时停止。
  Future<void> toggle(
    TextEditingController target, {
    void Function(SpeechInputFailure failure)? onFailure,
  }) async {
    if (_listeningTarget != null) {
      final same = identical(_listeningTarget, target);
      await stop();
      if (same) return;
    }
    _onFailure = onFailure;
    await _start(target);
  }

  Future<void> _start(TextEditingController target) async {
    if (unavailable) return;
    final session = ++_session;
    _target = target;
    _listeningTarget = target;
    _setStatus(SpeechInputStatus.preparing);
    try {
      await _recognizer.prepare();
      if (session != _session) return;
      _blocked = null;
      _anchorAt(target.value);
      _consumed = 0;
      _recognized = '';
      await _recognizer.start((
        onResult: (text, _) {
          if (session == _session) _write(text);
        },
        onDone: () {
          if (session == _session) _end();
        },
        onError: (failure) {
          if (session != _session) return;
          _end();
          if (failure == SpeechInputFailure.permissionDenied) {
            _blocked = failure;
            notifyListeners();
          }
          // 没听到语音时按钮恢复原状即为反馈，不另行提示。
          if (failure != SpeechInputFailure.noSpeech) _report(failure);
        },
      ));
      if (session != _session) return;
      _setStatus(SpeechInputStatus.listening);
    } on SpeechInputException catch (error) {
      if (session != _session) return;
      if (error.failure == SpeechInputFailure.permissionDenied ||
          error.failure == SpeechInputFailure.unavailable) {
        _blocked = error.failure;
      }
      _end();
      _report(error.failure);
    }
  }

  /// 开始收音（用于长按说话）。
  Future<void> startListening(
    TextEditingController target, {
    void Function(SpeechInputFailure failure)? onFailure,
  }) async {
    if (_listeningTarget != null) {
      await stop();
    }
    _onFailure = onFailure;
    await _start(target);
  }

  /// 取消本次收音并撤销本次已写入草稿的文字（用于上滑取消）。
  Future<void> cancel() async {
    if (_listeningTarget == null && _target == null) return;
    final target = _target;
    final inserted = _inserted;
    final anchor = _anchor;
    _listeningTarget = null;
    _end();
    if (target != null && inserted.isNotEmpty) {
      final text = target.text;
      final end = anchor + inserted.length;
      if (end <= text.length && text.substring(anchor, end) == inserted) {
        target.value = TextEditingValue(
          text: text.substring(0, anchor) + text.substring(end),
          selection: TextSelection.collapsed(offset: anchor),
        );
      }
    }
    try {
      await _recognizer.cancel();
    } on Exception {
      // 忽略取消时的底层异常。
    }
  }

  /// 结束收音；系统随后回送的最终结果仍写入草稿。
  Future<void> stop() async {
    if (_listeningTarget == null) return;
    final preparing = _status == SpeechInputStatus.preparing;
    _listeningTarget = null;
    _setStatus(SpeechInputStatus.idle);
    if (preparing) {
      _end();
      return;
    }
    try {
      await _recognizer.stop();
    } on Exception {
      _end();
    }
  }

  /// 发起方销毁时调用，立即结束属于它的会话。
  void release(TextEditingController target) {
    if (!identical(_target, target)) return;
    // 发起方在卸载阶段调用，此时不能同步通知其他订阅者重建。
    _end(notify: false);
    _recognizer.cancel().catchError((_) {});
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  void _anchorAt(TextEditingValue value) {
    final selection = value.selection;
    final length = value.text.length;
    _anchor = selection.isValid && selection.end <= length
        ? selection.end
        : length;
    _inserted = '';
  }

  void _write(String recognized) {
    final target = _target;
    if (target == null) return;
    final text = target.text;
    final end = _anchor + _inserted.length;
    final intact =
        end <= text.length && text.substring(_anchor, end) == _inserted;
    if (!intact) {
      // 草稿被用户改动：已写入的部分归用户所有，剩余识别文字从当前光标续写。
      _consumed = _recognized.length;
      _anchorAt(target.value);
    }
    _recognized = recognized;
    final pending = _consumed <= recognized.length
        ? recognized.substring(_consumed).trimLeft()
        : '';
    final before = text.substring(0, _anchor);
    final after = text.substring(intact ? end : _anchor);
    final next = pending.isEmpty ? '' : _separator(before, pending) + pending;
    if (intact && next == _inserted) return;
    _inserted = next;
    target.value = TextEditingValue(
      text: before + next + after,
      selection: TextSelection.collapsed(offset: before.length + next.length),
    );
  }

  /// 拉丁字母与数字之间补一个空格，中文等直接相连。
  static String _separator(String before, String next) {
    if (before.isEmpty) return '';
    bool word(int unit) =>
        (unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5a) ||
        (unit >= 0x61 && unit <= 0x7a) ||
        unit == 0x2c ||
        unit == 0x2e ||
        unit == 0x21 ||
        unit == 0x3f;
    return word(before.codeUnitAt(before.length - 1)) &&
            word(next.codeUnitAt(0))
        ? ' '
        : '';
  }

  void _end({bool notify = true}) {
    _session++;
    _target = null;
    _listeningTarget = null;
    _inserted = '';
    _recognized = '';
    _consumed = 0;
    if (notify) {
      _setStatus(SpeechInputStatus.idle);
    } else {
      _status = SpeechInputStatus.idle;
    }
  }

  void _report(SpeechInputFailure failure) {
    if (!_disposed) _onFailure?.call(failure);
  }

  void _setStatus(SpeechInputStatus next) {
    if (_disposed) return;
    _status = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session++;
    _target = null;
    _listeningTarget = null;
    _recognizer.dispose().catchError((_) {});
    super.dispose();
  }
}
