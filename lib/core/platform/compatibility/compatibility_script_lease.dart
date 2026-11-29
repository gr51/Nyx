// 跟踪原生脚本请求的身份、截止时间、撤销通知和宿主工作配额。
import 'dart:async';

const compatibilityScriptMaxTimeout = Duration(seconds: 30);

enum CompatibilityScriptRevocation {
  cancelled,
  timeout,
  stale,
  unavailable,
  closed,
}

/// 交给宿主的只读租约。动作提交前仍须检查 [isCurrent]。
final class CompatibilityScriptLease {
  CompatibilityScriptLease._(this.identity, this._expiresAt, this._now);

  /// 由平台租约签发，不能用作者 params 中的 document/request id 替代。
  final CompatibilityScriptIdentity identity;
  final Duration _expiresAt;
  final Duration Function() _now;

  final _ended = Completer<CompatibilityScriptRevocation?>();
  bool Function()? _check;
  CompatibilityScriptRevocation? _reason;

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
  Future<CompatibilityScriptRevocation?> get ended => _ended.future;
  CompatibilityScriptRevocation? get revocation => _reason;

  void _close(CompatibilityScriptRevocation? reason) {
    _check = null;
    _reason = reason;
    _ended.complete(reason);
  }
}

typedef CompatibilityScriptIdentity = ({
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

CompatibilityScriptIdentity? readCompatibilityScriptIdentity(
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

final class CompatibilityScriptLeaseRejection implements Exception {
  const CompatibilityScriptLeaseRejection(this.code);

  final String code;
}

final class _ScriptJob {
  _ScriptJob(this.identity, Duration expiresAt, Duration Function() now)
    : lease = CompatibilityScriptLease._(identity, expiresAt, now);

  final CompatibilityScriptIdentity identity;
  final CompatibilityScriptLease lease;
  final outcome = Completer<({Object? value, bool failed})>();
  Timer? timer;
}

/// 在可能并存的表面之间共用，避免替换表面后遗忘尚未结束的旧工作。
final class CompatibilityScriptWorkBudget {
  int _working = 0;
}

/// 活动请求可立即撤销；只有宿主工作实际结束后才归还工作配额。
final class CompatibilityScriptLeaseRegistry {
  CompatibilityScriptLeaseRegistry({
    CompatibilityScriptWorkBudget? workBudget,
    Duration Function()? monotonicNow,
  }) : _budget = workBudget ?? CompatibilityScriptWorkBudget(),
       _now = monotonicNow ?? _clock();

  static const _capacity = 16;
  final CompatibilityScriptWorkBudget _budget;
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
    revokeAll(CompatibilityScriptRevocation.stale);
    _generation = generation;
    _highWater = 0;
  }

  Future<Object?> run(
    CompatibilityScriptIdentity identity, {
    Duration? remainingTimeout,
    required bool Function() isCurrent,
    required Future<Object?> Function(CompatibilityScriptLease) dispatch,
  }) async {
    final id = identity.requestId;
    if (identity.generation != _generation || id <= _highWater) {
      throw const CompatibilityScriptLeaseRejection('stale');
    }
    // 容量拒绝也消耗序号，防止等到配额释放后重放同一个原生请求。
    _highWater = id;
    if (_budget._working >= _capacity || _active.length >= _capacity) {
      throw const CompatibilityScriptLeaseRejection('busy');
    }
    if (_active.values.any(
      (job) => job.identity.requestLeaseId == identity.requestLeaseId,
    )) {
      throw const CompatibilityScriptLeaseRejection('stale');
    }
    final timeout =
        remainingTimeout == null ||
            remainingTimeout > compatibilityScriptMaxTimeout
        ? compatibilityScriptMaxTimeout
        : remainingTimeout;
    if (timeout <= Duration.zero) {
      throw const CompatibilityScriptLeaseRejection('timeout');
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
            ? CompatibilityScriptRevocation.timeout
            : CompatibilityScriptRevocation.stale,
      );
      return false;
    };
    job.timer = Timer(
      timeout,
      () => _revoke(job, CompatibilityScriptRevocation.timeout),
    );
    _budget._working++;
    if (job.lease.isCurrent()) {
      unawaited(_dispatch(job, dispatch));
    } else {
      _budget._working--;
    }
    try {
      final outcome = await job.outcome.future;
      if (!job.lease.isCurrent()) {
        throw CompatibilityScriptLeaseRejection(
          (job.lease.revocation ?? CompatibilityScriptRevocation.stale).name,
        );
      }
      if (outcome.failed) {
        // 宿主异常可能带有路径、正文或模型信息，不透传。
        throw const CompatibilityScriptLeaseRejection('unavailable');
      }
      return outcome.value;
    } finally {
      _finish(job);
    }
  }

  Future<void> _dispatch(
    _ScriptJob job,
    Future<Object?> Function(CompatibilityScriptLease) dispatch,
  ) async {
    try {
      final value = await dispatch(job.lease);
      if (!job.outcome.isCompleted) {
        job.outcome.complete((value: value, failed: false));
      }
    } catch (error) {
      // 仅输出请求帧编号、方法与异常码前缀，不打印任何用户文本或路径。
      final code = error is StateError
          ? error.message.split(':').first.trim()
          : error is ArgumentError
          ? 'arg:${error.name ?? ''}'
          : '';
      // ignore: avoid_print
      print(
        'NyxScriptLease error: frame=${job.identity.frameId} '
        '${error.runtimeType} ${code.length > 48 ? code.substring(0, 48) : code}',
      );
      if (!job.outcome.isCompleted) {
        job.outcome.complete((value: null, failed: true));
      }
    } finally {
      _budget._working--;
    }
  }
  void revoke(
    CompatibilityScriptIdentity identity,
    CompatibilityScriptRevocation reason,
  ) {
    final job = _active[identity.requestId];
    if (job != null && job.identity == identity) _revoke(job, reason);
  }

  void revokeAll(CompatibilityScriptRevocation reason, {String? frameId}) {
    for (final job in _active.values.toList()) {
      if (frameId == null || job.identity.frameId == frameId) {
        _revoke(job, reason);
      }
    }
  }

  void _revoke(_ScriptJob job, CompatibilityScriptRevocation reason) {
    if (!_finish(job, reason)) return;
    if (!job.outcome.isCompleted) {
      job.outcome.complete((value: null, failed: true));
    }
  }

  bool _finish(_ScriptJob job, [CompatibilityScriptRevocation? reason]) {
    final id = job.identity.requestId;
    if (!identical(_active[id], job)) return false;
    _active.remove(id);
    job.timer?.cancel();
    job.timer = null;
    job.lease._close(reason);
    return true;
  }
}
