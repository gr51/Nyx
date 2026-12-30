// 串行管理预装工件的一次性处理账本，并先迁移旧显式卸载为持久墓碑。
import 'dart:async';
import 'dart:io';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/plugin_package.dart';
import 'plugin_installation_state_codec.dart';

final class PluginBundledBootstrap {
  PluginBundledBootstrap({
    required this._stateDirectory,
    required this._legacyDirectory,
    required Set<String> legacyBundledIds,
  }) : _legacyBundledIds = Set.unmodifiable(legacyBundledIds);

  final Future<Directory> Function() _stateDirectory;
  final Future<Directory> Function() _legacyDirectory;
  final Set<String> _legacyBundledIds;
  static final _queues = <String, Future<void>>{};
  static const _filename = PluginInstallationStateCodec.seedFilename;

  static Future<void> drainWrites() async {
    while (_queues.isNotEmpty) {
      await Future.wait(_queues.values.toList());
    }
  }

  /// 包操作与初始化共用队列和文件锁，删除不可能插入种子与账本提交之间。
  Future<T> serialized<T>(Future<T> Function(Directory state) operation) async {
    final root = await _stateDirectory();
    final key = (await root.resolveSymbolicLinks()).toLowerCase();
    final previous = _queues[key];
    final done = Completer<void>();
    _queues[key] = done.future;
    if (previous != null) await previous;
    RandomAccessFile? handle;
    try {
      final lock = File.fromUri(root.uri.resolve('.bootstrap.lock'));
      await _regularFile(lock, allowMissing: true);
      handle = await lock.open(mode: FileMode.append);
      await handle.lock(FileLock.blockingExclusive);
      return await operation(root);
    } finally {
      try {
        if (handle != null) {
          try {
            await handle.unlock();
          } finally {
            await handle.close();
          }
        }
      } finally {
        done.complete();
        if (identical(_queues[key], done.future)) _queues.remove(key);
      }
    }
  }

  Future<Set<String>> readProcessed(
    Directory root, {
    required bool Function() isCurrent,
  }) async {
    final file = File.fromUri(root.uri.resolve(_filename));
    await _regularFile(file, allowMissing: true);
    if (await file.exists()) {
      return Set<String>.of(
        PluginInstallationStateCodec.decodeSeed(await file.readAsBytes()),
      );
    }

    final legacy = File.fromUri(
      (await _legacyDirectory()).uri.resolve(
        PluginInstallationStateCodec.legacyInstalledFilename,
      ),
    );
    await _regularFile(legacy, allowMissing: true);
    final processed = <String>{};
    if (await legacy.exists()) {
      // 只有历史目录中已提供过的 ID 能由“缺失”证明显式卸载；新 ID 不受影响。
      final installed = PluginInstallationStateCodec.decodeIds(
        decodeStrictJson(await legacy.readAsBytes()),
      );
      processed.addAll(_legacyBundledIds.difference(installed));
    }
    // 先提交墓碑，即使随后工件损坏或进程退出，下次也不重新推断旧安装状态。
    await writeProcessed(root, processed, isCurrent: isCurrent);
    return processed;
  }

  Future<void> writeProcessed(
    Directory root,
    Set<String> processed, {
    required bool Function() isCurrent,
  }) async {
    _check(isCurrent);
    final bytes = PluginInstallationStateCodec.encodeSeed(processed);
    final target = File.fromUri(root.uri.resolve(_filename));
    await _regularFile(target, allowMissing: true);
    final staging = await root.createTemp('.bundled-seed-');
    try {
      final pending = File.fromUri(staging.uri.resolve(_filename));
      await pending.writeAsBytes(bytes, flush: true);
      _check(isCurrent);
      await pending.rename(target.path);
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // 已提交账本继续有效；未发布的暂存文件不参与读取。
      }
    }
  }
}

Future<void> _regularFile(File file, {bool allowMissing = false}) async {
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type != FileSystemEntityType.file &&
      !(allowMissing && type == FileSystemEntityType.notFound)) {
    _fail();
  }
}

void _check(bool Function() isCurrent) {
  if (!isCurrent()) {
    throw const PluginPackageException('stale', '插件操作已失效，请重试');
  }
}

Never _fail() =>
    throw const PluginPackageException('bootstrap', '插件初始化账本无效，请检查存储后重试');
