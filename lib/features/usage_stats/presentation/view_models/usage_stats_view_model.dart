// 管理用量时间窗与仓库换代读取，只发布当前读取结果并在释放后停止通知。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

class UsageStatsViewModel extends ChangeNotifier {
  UsageStatsViewModel({required UsageStatsRepository repository})
    : _repository = repository {
    _subscribeToChanges();
  }

  UsageStatsRepository _repository;
  StreamSubscription<void>? _changesSubscription;
  int _changesRevision = 0;

  void _subscribeToChanges() {
    final repository = _repository;
    final revision = ++_changesRevision;
    if (repository is UsageStatsChanges) {
      _changesSubscription = repository.changes.listen((_) {
        if (_disposed || revision != _changesRevision) return;
        unawaited(load());
      });
    }
  }
  UsagePeriod _period = UsagePeriod.last7Days;
  UsageSummary? _summary;
  bool _loading = true;
  String? _error;
  int _loadRevision = 0;
  bool _disposed = false;

  UsagePeriod get period => _period;
  UsageSummary? get summary => _summary;
  bool get loading => _loading;
  String? get error => _error;

  void replaceRepository(UsageStatsRepository repository) {
    if (_disposed || identical(repository, _repository)) return;
    unawaited(_changesSubscription?.cancel());
    _changesSubscription = null;
    _repository = repository;
    _subscribeToChanges();
    // 新代不能沿用旧代快照；load 同步递增版本，使旧成功和旧失败都失效。
    _summary = null;
    unawaited(load());
  }

  void selectPeriod(UsagePeriod period) {
    if (_disposed || period == _period) return;
    _period = period;
    unawaited(load());
  }

  Future<void> load() async {
    if (_disposed) return;
    final revision = ++_loadRevision;
    final repository = _repository;
    final period = _period;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final summary = await repository.summarize(period: period);
      if (_disposed || revision != _loadRevision) return;
      _summary = summary;
      _loading = false;
      notifyListeners();
    } catch (_) {
      if (_disposed || revision != _loadRevision) return;
      _loading = false;
      _error = '读取失败，请重试';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _loadRevision++;
    unawaited(_changesSubscription?.cancel());
    _changesSubscription = null;
    super.dispose();
  }
}
