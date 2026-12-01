// 将离线世界书试算放入独立 isolate，取消、替换、退出或超时均释放端口和计算。
import 'dart:async';
import 'dart:isolate';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_book_setting.dart';
import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/worldbook_activation.dart';
import '../../domain/services/worldbook_trial.dart';
import '../../domain/services/regex_matcher.dart';
import '../../domain/services/regex_pattern.dart';
import 'worldbook_json.dart';

final class IsolateWorldbookTrialRunner implements WorldbookCharacterTrialRunner {
  IsolateWorldbookTrialRunner({
    this.timeout = const Duration(seconds: 2),
    this.scanSettings = WorldbookTrial.settings,
    this.tokenizer,
  });
  final Duration timeout;
  final WorldbookScanSettings scanSettings;

  /// 沿用生产的空值哨兵，未明确匹配实际模型时不注入分词器。
  final WorldbookTokenizer? tokenizer;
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
    unawaited(job.start(book, sample, character, scanSettings, tokenizer));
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
    WorldbookScanSettings scanSettings,
    WorldbookTokenizer? tokenizer,
  ) async {
    try {
      final worker = await Isolate.spawn(
        _evaluate,
        (_replies.sendPort, book, sample, character, scanSettings, tokenizer),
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

void _evaluate(
  (
    SendPort,
    Worldbook,
    String,
    WorldbookCharacterContext?,
    WorldbookScanSettings,
    WorldbookTokenizer?,
  ) request,
) async {
  final (replies, book, sample, character, scanSettings, tokenizer) = request;
  Object response;
  try {
    final bookSettings = book.source?.bookSettings ??
        const WorldbookBookSettings.defaults();
    // 原书无法解析时只放弃差异说明，试算仍按已提取的词条继续。
    List<WorldbookBookSetting> unapplied;
    try {
      unapplied = unappliedWorldbookSettings(
        book.source,
        appliedSettings: bookSettings.copyWith(
          scanDepth: () => scanSettings.scanDepthOverride?.clamp(
            0, WorldbookBookSettings.maxScanDepth,
          ).toInt() ?? bookSettings.scanDepth,
          tokenBudget: () => tokenizer == null ? null : bookSettings.tokenBudget,
        ),
      );
    } on ResourceCatalogException {
      unapplied = const [];
    } on FormatException {
      unapplied = const [];
    }
    response = await WorldbookTrial.evaluateAsync(
      book,
      sample,
      regexMatcher: const _TrialRegexMatcher(),
      character: character,
      scanSettings: scanSettings,
      tokenizer: tokenizer,
      unappliedBookSettings: unapplied,
    );
  } on WorldbookTrialFailure catch (failure) {
    response = failure.kind;
  } on RegexFailure catch (failure) {
    response = switch (failure.kind) {
      RegexFailureKind.invalid => WorldbookTrialFailureKind.invalidBook,
      RegexFailureKind.timeout => WorldbookTrialFailureKind.timeout,
      // 超大匹配结果属于运行器限制，不代表输入格式错误或执行超时。
      RegexFailureKind.tooLarge => WorldbookTrialFailureKind.unavailable,
    };
  } catch (_) {
    response = WorldbookTrialFailureKind.unavailable;
  }
  Isolate.exit(replies, response);
}

/// 只在可由父级超时/取消直接终止的专用试算 isolate 内调用，不再衍生子 isolate。
final class _TrialRegexMatcher implements RegexMatcher {
  const _TrialRegexMatcher();

  @override
  Future<List<List<RegexHit>>> find(
    RegexPattern pattern,
    List<String> texts,
  ) async {
    try {
      final expression = pattern.compile();
      return [
        for (final text in texts)
          findRegexHits(expression, text, global: pattern.global),
      ];
    } on RegexPatternProblem catch (problem) {
      throw RegexFailure(RegexFailureKind.invalid, patternProblem: problem);
    } catch (_) {
      // 与生产匹配器一致，正则引擎无法完成执行时按匹配超时反馈。
      throw const RegexFailure(RegexFailureKind.timeout);
    }
  }
}
