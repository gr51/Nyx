// 按会话隔离插件生成配额，单次尝试幂等结算并阻断窗口内未知用量。
import 'dart:collection';

/// 插件共用会话配额，阈值集中配置；窗口内已接受的请求不退还次数。
final class PluginGenerationQuotaPolicy {
  const PluginGenerationQuotaPolicy({
    this.window = const Duration(hours: 1),
    this.maxRequests = 60,
    this.maxConcurrent = 1,
    this.maxReportedTokens = 100000,
  });

  final Duration window;
  final int maxRequests;
  final int maxConcurrent;
  final int maxReportedTokens;
}

enum PluginGenerationQuotaIssue {
  requestRate,
  concurrent,
  reportedTokens,
  unknownTokens,
}

enum PluginGenerationTokenReport { reported, unknown }

final class PluginGenerationQuotaException implements Exception {
  const PluginGenerationQuotaException(this.issue);

  final PluginGenerationQuotaIssue issue;

  @override
  String toString() => 'PluginGenerationQuotaException(${issue.name})';
}

final class PluginGenerationQuotaSnapshot {
  const PluginGenerationQuotaSnapshot({
    required this.requestCount,
    required this.activeRequests,
    required this.reportedTokens,
    required this.unknownTokenRequests,
    required this.lastRejection,
  });

  final int requestCount;
  final int activeRequests;

  /// 最近一个窗口内结算的真实 total token；不使用输入长度或输出上限估算。
  final int reportedTokens;

  /// 最近一个窗口内结算但缺少有效 total token 的请求数；非零时拒绝新请求。
  final int unknownTokenRequests;
  final PluginGenerationQuotaIssue? lastRejection;
}

/// 一个 HTTP 尝试的并发租约；取消、失败及完成均须结算，重复结算无效。
final class PluginGenerationQuotaLease {
  PluginGenerationQuotaLease._(this._owner, this._state);

  final PluginGenerationQuota _owner;
  final _SessionQuotaState _state;
  bool _finished = false;

  /// 仅接受本次尝试实际报告的总量；缺失时传 null，首个终态结算后不再改账。
  void finish({required int? reportedTotalTokens}) {
    if (_finished) return;
    _finished = true;
    _owner._finish(_state, reportedTotalTokens);
  }
}

/// 进程内滚动窗口配额。所有插件按 sessionId 聚合，不按插件轮换额度。
///
/// 请求次数按开始时间过期，报告用量按结算时间过期。未知用量保留 null，
/// 不推算、不当作零；窗口内有未知结算即拒绝后续请求，直到该结算过期。
/// 一次在途请求可超过 token 阈值，结算后阻止后续请求，直到相关报告过期。
final class PluginGenerationQuota {
  PluginGenerationQuota({
    this.policy = const PluginGenerationQuotaPolicy(),
  }) {
    if (policy.window <= Duration.zero ||
        policy.maxRequests <= 0 ||
        policy.maxConcurrent <= 0 ||
        policy.maxReportedTokens <= 0) {
      throw ArgumentError('插件生成配额必须为正数');
    }
  }

  final PluginGenerationQuotaPolicy policy;
  final _sessions = <String, _SessionQuotaState>{};
  // 进程内窗口使用单调时间，不受系统日期调整影响。
  final _clock = Stopwatch()..start();

  PluginGenerationQuotaSnapshot snapshot(String sessionId) {
    final state = _activeState(sessionId, _clock.elapsed);
    return PluginGenerationQuotaSnapshot(
      requestCount: state?.requests.length ?? 0,
      activeRequests: state?.activeRequests ?? 0,
      reportedTokens: state?.reportedTokens ?? 0,
      unknownTokenRequests: state?.unknownTokenRequests ?? 0,
      lastRejection: state?.lastRejection,
    );
  }

  PluginGenerationQuotaLease acquire({required String sessionId}) {
    final now = _clock.elapsed;
    final state = _activeState(sessionId, now) ??
        _sessions.putIfAbsent(sessionId, _SessionQuotaState.new);
    final issue = state.activeRequests >= policy.maxConcurrent
        ? PluginGenerationQuotaIssue.concurrent
        : state.requests.length >= policy.maxRequests
        ? PluginGenerationQuotaIssue.requestRate
        : state.unknownTokenRequests > 0
        ? PluginGenerationQuotaIssue.unknownTokens
        : state.reportedTokens >= policy.maxReportedTokens
        ? PluginGenerationQuotaIssue.reportedTokens
        : null;
    state.lastRejection = issue;
    if (issue != null) throw PluginGenerationQuotaException(issue);
    state.requests.addLast(now);
    state.activeRequests++;
    return PluginGenerationQuotaLease._(this, state);
  }

  void _finish(_SessionQuotaState state, int? total) {
    final now = _clock.elapsed;
    _expire(state, now);
    if (state.activeRequests > 0) state.activeRequests--;
    final reported = total != null && total >= 0 && total <= 0x7fffffff
        ? total
        : null;
    state.reports.addLast((time: now, tokens: reported));
    if (reported == null) {
      state.unknownTokenRequests++;
    } else {
      state.reportedTokens += reported;
    }
  }

  _SessionQuotaState? _activeState(String sessionId, Duration now) {
    if (sessionId.trim().isEmpty) throw ArgumentError('插件生成缺少会话身份');
    // 仅淘汰额度完全过期且没有在途租约的会话，切换页面不能重置额度。
    _sessions.removeWhere((_, state) {
      _expire(state, now);
      return state.activeRequests == 0 &&
          state.requests.isEmpty &&
          state.reports.isEmpty;
    });
    return _sessions[sessionId];
  }

  void _expire(_SessionQuotaState state, Duration now) {
    final cutoff = now - policy.window;
    while (state.requests.isNotEmpty && state.requests.first <= cutoff) {
      state.requests.removeFirst();
    }
    while (state.reports.isNotEmpty && state.reports.first.time <= cutoff) {
      final report = state.reports.removeFirst();
      if (report.tokens case final tokens?) {
        state.reportedTokens -= tokens;
      } else {
        state.unknownTokenRequests--;
      }
    }
  }
}

final class _SessionQuotaState {
  final requests = Queue<Duration>();
  final reports = Queue<({Duration time, int? tokens})>();
  int activeRequests = 0;
  int reportedTokens = 0;
  int unknownTokenRequests = 0;
  PluginGenerationQuotaIssue? lastRejection;
}
