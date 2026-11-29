// 冻结仓库的新写入并排空已接收的完整异步操作，避免关闭存储时截断业务提交。
import 'dart:async';

final class RepositoryOperationGate {
  final Set<Future<Object?>> _pending = {};
  bool _paused = false;
  bool _retired = false;

  bool get paused => _paused;
  bool get retired => _retired;

  Future<T> run<T>(FutureOr<T> Function() action, {bool writes = true}) {
    if (_retired || (_paused && writes)) {
      return Future<T>.error(StateError('仓库已暂停或关闭'));
    }
    // 操作可以同步触发关闭或备份；先登记完整业务 Future，再调用仓库实现。
    final completion = Completer<T>();
    final operation = completion.future;
    _pending.add(operation);
    unawaited(
      operation.then<void>(
        (_) {
          _pending.remove(operation);
        },
        onError: (Object _, StackTrace _) {
          _pending.remove(operation);
        },
      ),
    );
    completion.complete(Future<T>.sync(action));
    return operation;
  }

  void pause() => _paused = true;

  Future<void> drain({bool reportFailures = true}) async {
    // 暂停后仍可读；新读操作没有写副作用。关闭会先退役，禁止任何新增操作。
    // Future.wait 默认等待所有已登记操作，再报告失败。
    try {
      await Future.wait<Object?>(List.of(_pending));
    } catch (_) {
      // 关闭只等待操作结束，业务结果仍由各操作的调用方接收。
      if (reportFailures) rethrow;
    }
  }

  void resume() {
    // 备份期间也可能关闭旧所有者；释放租约不能重新启用它。
    if (!_retired) _paused = false;
  }

  void retire() {
    _paused = true;
    _retired = true;
  }
}
