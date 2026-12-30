// 跟踪原生脚本请求的身份、截止时间、撤销通知和宿主工作配额。
import 'dart:async';

const compatibilityScriptMaxTimeout = Duration(seconds: 180);

/// 沙箱调用可以透传给作者脚本的通用错误码；其余异常统一收敛为 unavailable。
const compatibilityScriptErrorCodes = {
  'busy',
  'conflict',
  'denied',
  'invalid',
  'limit',
  'revoked',
  'save_failed',
  'stale',
  'storage_needs_reset',
  'unavailable',
  'not_found',
};

enum SandboxScriptRevocation {
  cancelled,
  timeout,
  stale,
  unavailable,
  closed,
}

/// 交给宿主的只读租约。动作提交前仍须检查 [isCurrent]。
final class SandboxScriptLease {
  SandboxScriptLease._(this.identity, this._expiresAt, this._now);

  /// 由平台租约签发，不能用作者 params 中的 document/request id 替代。
  final SandboxScriptIdentity identity;
  final Duration _expiresAt;
  final Duration Function() _now;

  final _ended = Completer<SandboxScriptRevocation?>();
  bool Function()? _check;
  SandboxScriptRevocation? _reason;

  bool isCurrent() => _check?.call() ?? false;

  /// 单调时钟上的剩余时间；结束或撤销后恒为零，读取过期值也触发撤销。
  Duration get remainingTime {
    if (!isCurrent()) return Duration.zero;
    final remaining = _expiresAt - _now();
    if (remaining <= Duration.zero) {
      isCurrent();
      return Duration.zero;
    }
    return remaining;
  }

  /// 撤销时给出原因；请求正常结束（包括宿主错误）时给出 null。
  /// 撤销不等待宿主 Future，也不替宿主停止已经启动的工作。
  Future<SandboxScriptRevocation?> get ended => _ended.future;
  SandboxScriptRevocation? get revocation => _reason;

  void _close(SandboxScriptRevocation? reason) {
    _check = null;
    _reason = reason;
    _ended.complete(reason);
  }
}

typedef SandboxScriptIdentity = ({
  String sessionId,
  int epoch,
  int generation,
  String frameId,
  String documentUrl,
  int revision,
  int requestId,
  String requestLeaseId,
  String documentLeaseId,
});

final _leaseId = RegExp(r'^[0-9a-f]{48}$');
const _maxSafeInteger = 9007199254740991;

/// 平台签发的租约标识格式；表面与工作预算共用同一校验，不复制正则。
bool isCompatibilityLeaseId(String value) => _leaseId.hasMatch(value);

SandboxScriptIdentity? readCompatibilityScriptIdentity(
  Map<Object?, Object?> value,
) {
  final session = value['sessionId'];
  final epoch = value['epoch'];
  final generation = value['generation'];
  final frame = value['id'];
  final url = value['documentUrl'];
  final revision = value['revision'];
  final request = value['requestId'];
  final requestLease = value['requestLeaseId'];
  final documentLease = value['documentLeaseId'];
  if (session is! String ||
      epoch is! int ||
      epoch < 0 ||
      epoch > _maxSafeInteger ||
      generation is! int ||
      generation < 1 ||
      generation > _maxSafeInteger ||
      frame is! String ||
      url is! String ||
      url.isEmpty ||
      url.length > 512 ||
      revision is! int ||
      revision < 1 ||
      revision > _maxSafeInteger ||
      request is! int ||
      request < 1 ||
      request > _maxSafeInteger ||
      requestLease is! String ||
      requestLease.length != 48 ||
      !_leaseId.hasMatch(requestLease) ||
      documentLease is! String ||
      documentLease.length != 48 ||
      !_leaseId.hasMatch(documentLease)) {
    return null;
  }
  return (
    sessionId: session,
    epoch: epoch,
    generation: generation,
    frameId: frame,
    documentUrl: url,
    revision: revision,
    requestId: request,
    requestLeaseId: requestLease,
    documentLeaseId: documentLease,
  );
}

final class SandboxScriptLeaseRejection implements Exception {
  const SandboxScriptLeaseRejection(this.code);

  final String code;
}

final class _ScriptJob {
  _ScriptJob(this.identity, Duration expiresAt, Duration Function() now)
    : lease = SandboxScriptLease._(identity, expiresAt, now);

  final SandboxScriptIdentity identity;
  final SandboxScriptLease lease;
  final outcome = Completer<({Object? value, String? errorCode})>();
  Timer? timer;
  bool quotaAcquired = false;
}

/// 在可能并存的表面之间共用，限制所有活跃表面上的有效脚本租约并发总数。
final class SandboxScriptWorkBudget {
  int _working = 0;
}

/// 活动请求可立即撤销；配额随有效租约的生命周期归还，超时或撤销时幂等释放，避免挂起回调永久占满配额。
final class SandboxScriptLeaseRegistry {
  SandboxScriptLeaseRegistry({
    SandboxScriptWorkBudget? workBudget,
    Duration Function()? monotonicNow,
  }) : _budget = workBudget ?? SandboxScriptWorkBudget(),
       _now = monotonicNow ?? _clock();

  static const _capacity = 16;
  // 只透传固定通用错误码，绝不把异常文本、路径或正文带回脚本。
  static const _hostErrorCodes = compatibilityScriptErrorCodes;
  final SandboxScriptWorkBudget _budget;
  final Duration Function() _now;
  final _active = <int, _ScriptJob>{};
  int _generation = 0;
  int _highWater = 0;

  static Duration Function() _clock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  void beginGeneration(int generation) {
    if (generation <= _generation) return;
    revokeAll(SandboxScriptRevocation.stale);
    _generation = generation;
    _highWater = 0;
  }

  Future<Object?> run(
    SandboxScriptIdentity identity, {
    Duration? remainingTimeout,
    required bool Function() isCurrent,
    required Future<Object?> Function(SandboxScriptLease) dispatch,
  }) async {
    final id = identity.requestId;
    if (identity.generation != _generation || id <= _highWater) {
      throw const SandboxScriptLeaseRejection('stale');
    }
    // 容量拒绝也消耗序号，防止等到配额释放后重放同一个原生请求。
    _highWater = id;
    if (_budget._working >= _capacity || _active.length >= _capacity) {
      throw const SandboxScriptLeaseRejection('busy');
    }
    if (_active.values.any(
      (job) => job.identity.requestLeaseId == identity.requestLeaseId,
    )) {
      throw const SandboxScriptLeaseRejection('stale');
    }
    final timeout =
        remainingTimeout == null ||
            remainingTimeout > compatibilityScriptMaxTimeout
        ? compatibilityScriptMaxTimeout
        : remainingTimeout;
    if (timeout <= Duration.zero) {
      throw const SandboxScriptLeaseRejection('timeout');
    }
    final expiresAt = _now() + timeout;
    final job = _ScriptJob(identity, expiresAt, _now);
    _active[id] = job;
    job.lease._check = () {
      // 即使事件循环尚未调度计时器，也不能通过过期后的提交或确认。
      if (_now() < expiresAt) {
        try {
          if (isCurrent() &&
              identical(_active[id], job) &&
              _now() < expiresAt) {
            return true;
          }
        } catch (_) {
          // 宿主的有效性检查异常也应取消请求。
        }
      }
      _revoke(
        job,
        _now() >= expiresAt
            ? SandboxScriptRevocation.timeout
            : SandboxScriptRevocation.stale,
      );
      return false;
    };
    job.timer = Timer(
      timeout,
      () => _revoke(job, SandboxScriptRevocation.timeout),
    );
    _budget._working++;
    job.quotaAcquired = true;
    if (job.lease.isCurrent()) {
      unawaited(_dispatch(job, dispatch));
    } else {
      _releaseQuota(job);
    }
    try {
      final outcome = await job.outcome.future;
      if (!job.lease.isCurrent()) {
        throw SandboxScriptLeaseRejection(
          (job.lease.revocation ?? SandboxScriptRevocation.stale).name,
        );
      }
      if (outcome.errorCode case final code?) {
        throw SandboxScriptLeaseRejection(code);
      }
      return outcome.value;
    } finally {
      _finish(job);
    }
  }

  Future<void> _dispatch(
    _ScriptJob job,
    Future<Object?> Function(SandboxScriptLease) dispatch,
  ) async {
    try {
      final value = await dispatch(job.lease);
      if (!job.outcome.isCompleted) {
        job.outcome.complete((value: value, errorCode: null));
      }
    } catch (error) {
      final code =
          error is StateError && _hostErrorCodes.contains(error.message)
          ? error.message.toString()
          : 'unavailable';
      if (!job.outcome.isCompleted) {
        job.outcome.complete((value: null, errorCode: code));
      }
    } finally {
      _releaseQuota(job);
    }
  }

  void _releaseQuota(_ScriptJob job) {
    if (!job.quotaAcquired) return;
    job.quotaAcquired = false;
    if (_budget._working > 0) {
      _budget._working--;
    }
  }

  void revoke(
    SandboxScriptIdentity identity,
    SandboxScriptRevocation reason,
  ) {
    final job = _active[identity.requestId];
    if (job != null && job.identity == identity) _revoke(job, reason);
  }

  void revokeAll(SandboxScriptRevocation reason, {String? frameId}) {
    for (final job in _active.values.toList()) {
      if (frameId == null || job.identity.frameId == frameId) {
        _revoke(job, reason);
      }
    }
  }

  void _revoke(_ScriptJob job, SandboxScriptRevocation reason) {
    if (!_finish(job, reason)) return;
    if (!job.outcome.isCompleted) {
      job.outcome.complete((value: null, errorCode: reason.name));
    }
  }

  bool _finish(_ScriptJob job, [SandboxScriptRevocation? reason]) {
    final id = job.identity.requestId;
    if (!identical(_active[id], job)) return false;
    _active.remove(id);
    job.timer?.cancel();
    job.timer = null;
    job.lease._close(reason);
    _releaseQuota(job);
    return true;
  }
}
