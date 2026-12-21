// 管理显式离线试算的输入与结果，输入变化、替换、取消和销毁后拒绝旧任务回写。
import 'package:flutter/foundation.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/services/worldbook_trial.dart';

final class WorldbookTrialViewModel extends ChangeNotifier {
  WorldbookTrialViewModel(this._runner);
  final WorldbookTrialRunner _runner;
  String _sample = '';
  int _attempt = 0;
  bool _disposed = false;
  bool busy = false;
  WorldbookTrialResult? result;
  String? error;

  bool get supportsCharacter => _runner is WorldbookCharacterTrialRunner;

  void setSample(String value) {
    if (_disposed || value == _sample) return;
    _sample = value;
    cancel();
  }

  Future<void> run(Worldbook book, {WorldbookCharacterContext? character}) async {
    if (_disposed) return;
    final attempt = ++_attempt;
    _runner.cancel();
    result = null;
    error = null;
    busy = true;
    notifyListeners();
    try {
      final runner = _runner;
      final outcome = runner is WorldbookCharacterTrialRunner
          ? await runner.run(book, _sample, character: character)
          : character == null
          ? await runner.run(book, _sample)
          : throw const WorldbookTrialFailure(WorldbookTrialFailureKind.unavailable);
      if (!_disposed && attempt == _attempt) result = outcome;
    } on WorldbookTrialFailure catch (failure) {
      if (_disposed || attempt != _attempt) return;
      error = switch (failure.kind) {
        WorldbookTrialFailureKind.emptySample => '请输入示例对话。',
        WorldbookTrialFailureKind.sampleTooLarge => '示例过长，请缩减后重试。',
        WorldbookTrialFailureKind.invalidBook => '词条内容不符合要求，请返回编辑器修改。',
        WorldbookTrialFailureKind.bookTooLarge => '世界书内容超出限制，请缩减后重试。',
        WorldbookTrialFailureKind.expansionTooLarge => '宏展开量超出限制，请缩减后重试。',
        WorldbookTrialFailureKind.cancelled => null,
        WorldbookTrialFailureKind.timeout => '试算超时，请缩减示例或世界书后重试。',
        WorldbookTrialFailureKind.unavailable => '无法完成离线试算，请重试。',
      };
    } catch (_) {
      if (!_disposed && attempt == _attempt) error = '无法完成离线试算，请重试。';
    } finally {
      if (!_disposed && attempt == _attempt) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void cancel() {
    if (_disposed) return;
    _attempt++;
    _runner.cancel();
    busy = false;
    result = null;
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _attempt++;
    _runner.close();
    super.dispose();
  }
}
