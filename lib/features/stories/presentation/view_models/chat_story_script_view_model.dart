// 管理当前会话剧情剧本的独立草稿与显式保存，支持分幕增删、排序、标记与推进。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/chat_story_script.dart';

final class ChatStoryScriptViewModel extends ChangeNotifier {
  ChatStoryScriptViewModel(this.initial)
    : enabled = initial.enabled,
      outline = initial.outline,
      _beats = [...initial.beats],
      currentBeatId = initial.currentBeatId,
      depthText = '${initial.depth}',
      role = initial.role;

  final ChatStoryScript initial;
  bool enabled;
  String outline;
  final List<StoryBeat> _beats;
  String? currentBeatId;
  String depthText;
  PromptRole role;
  bool _saving = false;
  String? error;
  bool _disposed = false;
  ChatStoryScript? _saved;

  bool get saving => _saving;
  List<StoryBeat> get beats => List<StoryBeat>.unmodifiable(_beats);

  ChatStoryScript get _baseline => _saved ?? initial;

  bool get hasChanges =>
      enabled != _baseline.enabled ||
      outline != _baseline.outline ||
      !listEquals(_beats, _baseline.beats) ||
      currentBeatId != _baseline.currentBeatId ||
      depthText != '${_baseline.depth}' ||
      role != _baseline.role;

  int? get currentBeatIndex {
    if (_beats.isEmpty) return null;
    if (currentBeatId != null) {
      final index = _beats.indexWhere((beat) => beat.id == currentBeatId);
      if (index >= 0 && !_beats[index].done) return index;
    }
    final open = _beats.indexWhere((beat) => !beat.done);
    return open >= 0 ? open : null;
  }

  bool get canAddBeat => !saving && _beats.length < ChatStoryScript.maxBeats;

  void update({
    bool? enabled,
    String? outline,
    String? depth,
    PromptRole? role,
  }) {
    if (saving) return;
    this.enabled = enabled ?? this.enabled;
    this.outline = outline ?? this.outline;
    depthText = depth ?? depthText;
    this.role = role ?? this.role;
    error = null;
    notifyListeners();
  }

  bool addBeat({required String title, required String goal}) {
    if (!canAddBeat) return false;
    final beat = StoryBeat(
      id: 'beat-${newOpaqueId()}',
      title: title.trim(),
      goal: goal.trim(),
    );
    if (!beat.valid) return false;
    _beats.add(beat);
    currentBeatId ??= beat.id;
    error = null;
    notifyListeners();
    return true;
  }

  bool editBeat(String id, {required String title, required String goal}) {
    if (saving) return false;
    final index = _beats.indexWhere((beat) => beat.id == id);
    if (index < 0) return false;
    final updated = _beats[index].copyWith(
      title: title.trim(),
      goal: goal.trim(),
    );
    if (!updated.valid) return false;
    _beats[index] = updated;
    error = null;
    notifyListeners();
    return true;
  }

  void toggleBeatDone(String id) {
    if (saving) return;
    final index = _beats.indexWhere((beat) => beat.id == id);
    if (index < 0) return;
    final nextDone = !_beats[index].done;
    _beats[index] = _beats[index].copyWith(done: nextDone);
    if (nextDone && currentBeatId == id) {
      currentBeatId = _nextOpenBeatId(afterIndex: index);
    }
    error = null;
    notifyListeners();
  }

  void setCurrentBeat(String id) {
    if (saving) return;
    final index = _beats.indexWhere((beat) => beat.id == id);
    if (index < 0) return;
    if (_beats[index].done) {
      _beats[index] = _beats[index].copyWith(done: false);
    }
    currentBeatId = id;
    error = null;
    notifyListeners();
  }

  /// 将当前幕标记完成并切换到下一未完成幕。
  void advanceCurrentBeat() {
    if (saving) return;
    final index = currentBeatIndex;
    if (index == null) return;
    _beats[index] = _beats[index].copyWith(done: true);
    currentBeatId = _nextOpenBeatId(afterIndex: index);
    error = null;
    notifyListeners();
  }

  void moveBeat(int index, int delta) {
    if (saving) return;
    final target = index + delta;
    if (index < 0 ||
        index >= _beats.length ||
        target < 0 ||
        target >= _beats.length) {
      return;
    }
    final beat = _beats.removeAt(index);
    _beats.insert(target, beat);
    error = null;
    notifyListeners();
  }

  void removeBeat(String id) {
    if (saving) return;
    final index = _beats.indexWhere((beat) => beat.id == id);
    if (index < 0) return;
    _beats.removeAt(index);
    if (currentBeatId == id) {
      currentBeatId = _nextOpenBeatId(afterIndex: index - 1);
    }
    error = null;
    notifyListeners();
  }

  String? _nextOpenBeatId({required int afterIndex}) {
    for (var i = afterIndex + 1; i < _beats.length; i++) {
      if (!_beats[i].done) return _beats[i].id;
    }
    for (final beat in _beats) {
      if (!beat.done) return beat.id;
    }
    return null;
  }

  Future<bool> save(Future<String?> Function(ChatStoryScript) store) async {
    if (saving) return false;
    final depth = int.tryParse(depthText.trim());
    final resolvedCurrentId =
        currentBeatId != null &&
            _beats.any((beat) => beat.id == currentBeatId && !beat.done)
        ? currentBeatId
        : null;
    final script = ChatStoryScript(
      enabled: enabled,
      outline: outline,
      beats: _beats,
      currentBeatId: resolvedCurrentId,
      depth: depth ?? -1,
      role: role,
    );
    if (!script.valid) {
      error =
          '大纲最多 ${ChatStoryScript.maxOutlineLength} 字，深度需为 0–${ChatStoryScript.maxDepth} 的整数';
      notifyListeners();
      return false;
    }
    _saving = true;
    error = null;
    notifyListeners();
    String? failure;
    try {
      failure = await store(script);
    } catch (_) {
      failure = '剧情剧本未能保存，请重试';
    } finally {
      _saving = false;
    }
    if (_disposed) return false;
    error = failure;
    if (failure == null) {
      currentBeatId = resolvedCurrentId;
      _saved = script;
    }
    notifyListeners();
    return failure == null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
