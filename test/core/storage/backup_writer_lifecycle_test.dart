// 验证应用写入者注册表失败时仍等待全部已接受操作且隔离废弃实例。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

final class _Writer implements BackupWriterLifecycleOwner {
  _Writer(this.pending);

  final Future<void> pending;
  bool paused = false;
  bool retired = false;
  int resumes = 0;

  @override
  void pauseForBackup() { paused = true; }

  @override
  Future<void> drainForBackup() => pending;

  @override
  Future<void> resumeAfterBackup() async {
    resumes++;
    paused = false;
  }

  @override
  void retireAfterRestore() { retired = true; }
}

void main() {
  test('failed owner cannot release others before all accepted writes finish', () async {
    final registry = BackupWriterLifecycleRegistry();
    final failure = Completer<void>();
    final accepted = Completer<void>();
    final first = _Writer(failure.future);
    final second = _Writer(accepted.future);
    registry.register(first);
    registry.register(second);
    final acquiring = registry.quiesce();
    final rejected = expectLater(acquiring, throwsStateError);
    failure.completeError(StateError('synthetic writer failure'));
    await failure.future.then<void>((_) {}, onError: (Object _) {});
    expect(registry.paused, isTrue);
    expect(first.resumes, 0);
    expect(second.resumes, 0);
    accepted.complete();
    await rejected;
    expect(registry.paused, isFalse);
    expect(first.resumes, 1);
    expect(second.resumes, 1);
  });

  test('unregistered replacement remains owned and cannot register twice', () async {
    final registry = BackupWriterLifecycleRegistry();
    final lease = await registry.quiesce();
    lease.commitReplacement();
    final writer = _Writer(Future<void>.value());
    final unregister = registry.register(writer);
    unregister();
    expect(() => registry.register(writer), throwsStateError);
    await registry.settleAbandonedReplacements();
    expect(writer.retired, isTrue);
    expect(writer.resumes, 0);
    expect(() => registry.register(writer), throwsStateError);
    await lease.release();
  });
}
