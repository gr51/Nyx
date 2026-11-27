// 将离线世界书试算放入独立 isolate，取消、替换、退出或超时均释放端口和计算。
import 'dart:async';
import 'dart:isolate';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/services/worldbook_trial.dart';

final class IsolateWorldbookTrialRunner implements WorldbookCharacterTrialRunner {
  IsolateWorldbookTrialRunner({this.timeout = const Duration(seconds: 2)});
  final Duration timeout;
  _TrialJob? _active;
  bool _closed = false;

  @override
  Future<WorldbookTrialResult> run(
    Worldbook book,
    String sample, {
    WorldbookCharacterContext? character,
  }) {
    cancel();
    if (_closed) {
      return Future.error(
        const WorldbookTrialFailure(WorldbookTrialFailureKind.unavailable),
      );
    }
    final job = _active = _TrialJob(timeout);
    unawaited(job.start(book, sample, character));
    return job.result.future.whenComplete(() {
      if (identical(_active, job)) _active = null;
    });
  }

  @override
  void cancel() {
    final job = _active;
    _active = null;
    job?.fail(WorldbookTrialFailureKind.cancelled);
  }

  @override
  void close() {
    _closed = true;
    cancel();
  }
}

final class _TrialJob {
  _TrialJob(Duration timeout) {
    _replies.listen((message) {
      if (message is WorldbookTrialResult) {
        if (result.isCompleted) return;
        result.complete(message);
        _release();
      } else {
        fail(
          message is WorldbookTrialFailureKind
              ? message
              : WorldbookTrialFailureKind.unavailable,
        );
      }
    });
    _timer = Timer(timeout, () => fail(WorldbookTrialFailureKind.timeout));
  }
  final result = Completer<WorldbookTrialResult>();
  final _replies = ReceivePort();
  late final Timer _timer;
  Isolate? _worker;

  Future<void> start(
    Worldbook book,
    String sample,
    WorldbookCharacterContext? character,
  ) async {
    try {
      final worker = await Isolate.spawn(
        _evaluate,
        (_replies.sendPort, book, sample, character),
        onError: _replies.sendPort,
        onExit: _replies.sendPort,
        debugName: 'nyx-worldbook-trial',
      );
      if (result.isCompleted) {
        worker.kill(priority: Isolate.immediate);
      } else {
        _worker = worker;
      }
    } catch (_) {
      fail(WorldbookTrialFailureKind.unavailable);
    }
  }

  void fail(WorldbookTrialFailureKind kind) {
    if (result.isCompleted) return;
    result.completeError(WorldbookTrialFailure(kind));
    _release();
  }

  void _release() {
    _timer.cancel();
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _replies.close();
  }
}

void _evaluate((SendPort, Worldbook, String, WorldbookCharacterContext?) request) {
  final (replies, book, sample, character) = request;
  Object response;
  try {
    response = WorldbookTrial.evaluate(book, sample, character: character);
  } on WorldbookTrialFailure catch (failure) {
    response = failure.kind;
  } catch (_) {
    response = WorldbookTrialFailureKind.unavailable;
  }
  Isolate.exit(replies, response);
}
