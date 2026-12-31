// 在同一加密存储身份间串行协调读写，失败释放队列且不跨测试存储串用。
import 'dart:async';

import 'package:nyx/core/platform/secure_value_store.dart';

abstract final class ModelConfigurationWriteQueue {
  static final _platform = Object();
  static final _tails = Expando<Future<void>>();

  /// Call only after model configuration scheduling is stopped for restore.
  static Future<void> drainWrites(SecureValueStore store) =>
      run(store, () async {});

  static Future<T> run<T>(
    SecureValueStore store,
    Future<T> Function() action,
  ) async {
    final identity = store is FlutterSecureValueStore ? _platform : store;
    final previous = _tails[identity];
    final release = Completer<void>();
    final turn = release.future;
    _tails[identity] = turn;
    if (previous != null) {
      await previous;
    }
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(_tails[identity], turn)) {
        _tails[identity] = null;
      }
    }
  }
}
