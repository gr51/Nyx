// 在应用文档目录中读取并原子写入首次引导完成标记。
import 'dart:async';
import 'dart:io';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/repositories/onboarding_repository.dart';

/// Publishes a small completion marker in documents, never in temporary cache.
final class LocalOnboardingRepository implements OnboardingRepository {
  const LocalOnboardingRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() _documentsDirectory;
  static const _contents = 'nyx-onboarding-v1\n';

  /// 同一进程内的读取与发布按顺序执行：Windows 上并发读写同一个标记文件
  /// 会以共享冲突失败，串行化后并发完成调用只发布一次。
  static Future<void> _tail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      try {
        await previous;
        return await operation();
      } finally {
        done.complete();
      }
    }();
  }

  Future<Directory> _root() async {
    final documents = await _documentsDirectory();
    return Directory.fromUri(documents.uri.resolve('$appStateDirectoryName/'));
  }

  File _marker(Directory directory) =>
      File.fromUri(directory.uri.resolve('onboarding-completed'));

  @override
  Future<bool> hasCompleted() =>
      _serialized(() async => _isComplete(_marker(await _root())));

  Future<bool> _isComplete(File marker) async {
    if (!await marker.exists()) return false;
    if (await marker.length() != _contents.length) return false;
    final bytes = await marker.readAsBytes();
    final expected = _contents.codeUnits;
    if (bytes.length != expected.length) return false;
    for (var index = 0; index < bytes.length; index++) {
      if (bytes[index] != expected[index]) return false;
    }
    return true;
  }

  @override
  Future<void> markCompleted() => _serialized(_publish);

  Future<void> _publish() async {
    final root = await _root();
    await root.create(recursive: true);
    final marker = _marker(root);
    if (await _isComplete(marker)) return;
    final staging = await root.createTemp('.onboarding-');
    try {
      final pending = _marker(staging);
      await pending.writeAsString(_contents, flush: true);
      try {
        await pending.rename(marker.path);
      } on FileSystemException {
        // A second instance may have published the same marker meanwhile.
        if (!await _isComplete(marker)) rethrow;
      }
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
