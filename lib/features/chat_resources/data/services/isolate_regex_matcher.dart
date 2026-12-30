// 在可随时终止的后台 isolate 里做正则匹配：失控的表达式到时即被中止，下次匹配另起一个。
import 'dart:async';
import 'dart:isolate';

import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_pattern.dart';

/// Matches off the calling isolate, one request after another.
///
/// A backtracking expression can run for longer than anyone will wait, and
/// nothing can interrupt it from inside. A worker of its own can be killed
/// from outside, which is all [timeout] relies on.
final class IsolateRegexMatcher implements RegexMatcher {
  IsolateRegexMatcher({this.timeout = const Duration(seconds: 2)});

  /// How long one request may take before its worker is given up on.
  final Duration timeout;

  _Worker? _worker;
  Future<void> _turn = Future.value();
  bool _closed = false;

  @override
  Future<List<List<RegexHit>>> find(RegexPattern pattern, List<String> texts) {
    final result = _turn.then((_) => _find(pattern, texts));
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<List<List<RegexHit>>> _find(
    RegexPattern pattern,
    List<String> texts,
  ) async {
    if (_closed) throw const RegexFailure(RegexFailureKind.timeout);
    final worker = await _getWorker();
    final Object? reply;
    try {
      reply = await worker
          .ask([
            pattern.source,
            pattern.ignoreCase,
            pattern.multiLine,
            pattern.dotAll,
            pattern.unicode,
            pattern.global,
            texts,
          ])
          .timeout(timeout);
    } on TimeoutException {
      // A timed-out match cannot safely reuse its worker.
      worker.kill();
      if (identical(_worker, worker)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    }
    // 回复可能先完成，而 close 在 await 恢复前关闭了匹配器。
    if (_closed) throw const RegexFailure(RegexFailureKind.timeout);
    if (reply is! List) {
      if (reply == _invalid) throw const RegexFailure(RegexFailureKind.invalid);
      _worker?.kill();
      _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    }
    try {
      if (reply.length != 2 || reply[0] is! List || reply[1] is! List) {
        throw const FormatException('Malformed regex worker reply');
      }
      final names = (reply[0] as List).cast<String>();
      final batches = reply[1] as List;
      if (batches.length != texts.length) {
        throw const FormatException('Regex worker batch count mismatch');
      }
      return [
        for (final hits in batches)
          [
            for (final hit in hits as List)
              RegexHit(
                start: hit[0] as int,
                end: hit[1] as int,
                groups: (hit[2] as List).cast<String?>(),
                named: {
                  for (final (index, name) in names.indexed)
                    name: (hit[3] as List)[index] as String?,
                },
              ),
          ],
      ];
    } on FormatException {
      worker.kill();
      if (identical(_worker, worker)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    } on TypeError {
      worker.kill();
      if (identical(_worker, worker)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    } on RangeError {
      worker.kill();
      if (identical(_worker, worker)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    }
  }

  Future<_Worker> _getWorker() async {
    final worker = _worker;
    if (worker != null) return worker;

    // 在启动前取得所有权，让 close 也能结束尚未握手的请求。
    final starting = _worker = _Worker();
    try {
      await starting.start(timeout);
    } on TimeoutException {
      starting.kill();
      if (identical(_worker, starting)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    } catch (error, stackTrace) {
      starting.kill();
      if (identical(_worker, starting)) _worker = null;
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (_closed) {
      starting.kill();
      if (identical(_worker, starting)) _worker = null;
      throw const RegexFailure(RegexFailureKind.timeout);
    }
    return starting;
  }

  /// Ends the worker; later requests fail.
  void close() {
    _closed = true;
    _worker?.kill();
    _worker = null;
  }
}

const _invalid = 'invalid';
const _failed = 'failed';

final class _Worker {
  _Worker() {
    _pending = _ready;
    _replies.listen((message) {
      final pending = _pending;
      _pending = null;
      pending?.complete(message);
    });
  }

  Isolate? _isolate;
  final _replies = ReceivePort();
  final _ready = Completer<Object?>();
  late final SendPort _requests;
  Completer<Object?>? _pending;
  bool _killed = false;

  Future<void> start(Duration timeout) async {
    unawaited(_spawn());
    try {
      final ready = await _ready.future.timeout(timeout);
      if (ready is! SendPort) {
        throw const RegexFailure(RegexFailureKind.timeout);
      }
      _requests = ready;
    } on TimeoutException {
      kill();
      rethrow;
    } catch (_) {
      kill();
      rethrow;
    }
  }

  Future<void> _spawn() async {
    try {
      final isolate = await Isolate.spawn(
        _serve,
        _replies.sendPort,
        debugName: 'nyx-regex',
      );
      // 关闭或超时可能先于 spawn 返回，迟到的句柄也必须终止。
      if (_killed) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (error, stackTrace) {
      if (!_ready.isCompleted) _ready.completeError(error, stackTrace);
      kill();
    }
  }

  Future<Object?> ask(List<Object?> request) {
    if (_killed) return Future.value(_failed);
    final pending = _pending = Completer<Object?>();
    _requests.send(request);
    return pending.future;
  }

  void kill() {
    if (_killed) return;
    _killed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _replies.close();
    if (!_ready.isCompleted) _ready.complete(_failed);
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete(_failed);
  }
}

/// The worker: answers each request with the names of the pattern's groups
/// and, per text, its hits as `[start, end, groups, named values]`; or with
/// [_invalid] or [_failed].
void _serve(SendPort replies) {
  final requests = ReceivePort();
  replies.send(requests.sendPort);
  requests.listen((message) {
    final request = message as List;
    final RegExp expression;
    try {
      expression = RegexPattern(
        source: request[0] as String,
        ignoreCase: request[1] as bool,
        multiLine: request[2] as bool,
        dotAll: request[3] as bool,
        unicode: request[4] as bool,
      ).compile();
    } on FormatException {
      replies.send(_invalid);
      return;
    }
    try {
      final found = [
        for (final text in request[6] as List)
          findRegexHits(expression, text as String, global: request[5] as bool),
      ];
      // Every hit of one pattern names the same groups.
      final names = [
        ...?found
            .where((hits) => hits.isNotEmpty)
            .firstOrNull
            ?.first
            .named
            .keys,
      ];
      replies.send([
        names,
        [
          for (final hits in found)
            [
              for (final hit in hits)
                [
                  hit.start,
                  hit.end,
                  hit.groups,
                  [for (final name in names) hit.named[name]],
                ],
            ],
        ],
      ]);
    } catch (_) {
      // The engine itself gave up, as on a stack it could not grow.
      replies.send(_failed);
    }
  });
}
