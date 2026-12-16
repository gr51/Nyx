// 管理用量时间窗、用途筛选与仓库换代读取，只发布当前读取结果并在释放后停止通知。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_query.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

class UsageStatsViewModel extends ChangeNotifier {
  UsageStatsViewModel({required this._repository}) {
    _subscribeToChanges();
  }

  UsageStatsRepository _repository;
  StreamSubscription<void>? _changesSubscription;
  int _changesRevision = 0;

  void _subscribeToChanges() {
    final repository = _repository;
    final revision = ++_changesRevision;
    if (repository case final UsageStatsChanges notifier) {
      _changesSubscription = notifier.changes.listen((_) {
        if (_disposed || revision != _changesRevision) return;
        unawaited(load());
      });
    }
  }

  UsageQuery _query = const UsageQuery();
  UsageReport? _report;
  bool _loading = true;
  String? _error;
  int _loadRevision = 0;
  bool _disposed = false;

  UsageQuery get query => _query;
  UsageWindow get window => _query.window;
  UsagePurpose? get purpose => _query.purpose;
  UsageReport? get report => _report;
  bool get loading => _loading;
  String? get error => _error;

  /// 仅细分账本能按用途筛选；只有汇总接口的仓库不显示用途选择。
  bool get supportsPurpose => _repository is UsageStatsReports;

  void replaceRepository(UsageStatsRepository repository) {
    if (_disposed || identical(repository, _repository)) return;
    unawaited(_changesSubscription?.cancel());
    _changesSubscription = null;
    _repository = repository;
    if (!supportsPurpose) _query = UsageQuery(window: _query.window);
    _subscribeToChanges();
    // 新代不能沿用旧代快照；load 同步递增版本，使旧成功和旧失败都失效。
    _report = null;
    unawaited(load());
  }

  void selectWindow(UsageWindow window) {
    if (_disposed || window == _query.window) return;
    _query = UsageQuery(window: window, purpose: _query.purpose);
    unawaited(load());
  }

  void selectPurpose(UsagePurpose? purpose) {
    if (_disposed || !supportsPurpose || purpose == _query.purpose) return;
    _query = UsageQuery(window: _query.window, purpose: purpose);
    unawaited(load());
  }

  Future<void> load() async {
    if (_disposed) return;
    final revision = ++_loadRevision;
    final repository = _repository;
    final query = _query;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final report = repository is UsageStatsReports
          ? await (repository as UsageStatsReports).report(query)
          : _fromSummary(
              query,
              await repository.summarize(period: _periodFor(query.window)),
            );
      if (_disposed || revision != _loadRevision) return;
      _report = report;
      _loading = false;
      notifyListeners();
    } catch (_) {
      if (_disposed || revision != _loadRevision) return;
      _loading = false;
      _error = '读取失败，请重试';
      notifyListeners();
    }
  }

  static UsagePeriod _periodFor(UsageWindow window) => switch (window) {
    UsageWindow.today => UsagePeriod.last24Hours,
    UsageWindow.last7Days => UsagePeriod.last7Days,
    UsageWindow.last30Days => UsagePeriod.last30Days,
    UsageWindow.all => UsagePeriod.all,
  };

  /// 旧汇总不分字段记录缺报数；不完整请求统一计为三项缺报，已报告值作为下界。
  static UsageReport _fromSummary(UsageQuery query, UsageSummary summary) {
    UsageCounters counters(UsageTotals totals) {
      final missing = totals.requestCount - totals.completeUsageCount;
      TokenAmount amount(int known) => TokenAmount(
        known: known,
        unknownCount: missing,
        requestCount: totals.requestCount,
      );
      return UsageCounters(
        requestCount: totals.requestCount,
        successCount: totals.successCount,
        input: amount(totals.reportedInputTokens),
        output: amount(totals.reportedOutputTokens),
        total: amount(totals.reportedTotalTokens),
      );
    }

    final total = counters(summary);
    return UsageReport(
      query: query,
      asOf: summary.asOf,
      requestCount: total.requestCount,
      successCount: total.successCount,
      input: total.input,
      output: total.output,
      total: total.total,
      untaggedCount: 0,
      daily: [
        for (final day in summary.daily)
          () {
            final item = counters(day);
            return DailyUsageCounters(
              day: day.day,
              requestCount: item.requestCount,
              successCount: item.successCount,
              input: item.input,
              output: item.output,
              total: item.total,
            );
          }(),
      ],
    );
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
