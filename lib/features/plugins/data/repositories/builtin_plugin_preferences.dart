// 迁移并保存插件全局启用覆盖，安装事实由真实包版本索引管理。
import 'dart:async';
import 'dart:io';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/plugin_package.dart';
import '../services/plugin_installation_state_codec.dart';

final class LocalBuiltinPluginPreferencesRepository {
  const LocalBuiltinPluginPreferencesRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
    this._supportDirectory = getApplicationSupportDirectory,
    this._rootDirectory,
    this._legacyDirectory,
  });

  final Future<Directory> Function() _documentsDirectory;
  final Future<Directory> Function() _supportDirectory;
  final Future<Directory> Function()? _rootDirectory;
  final Future<Directory> Function()? _legacyDirectory;
  static Future<void> _tail = Future<void>.value();

  static Future<void> drainWrites() => _tail;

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

  Future<Directory> get rootDirectory => _resolveRootDirectory();
  Future<Directory> get legacyDirectory => _resolveLegacyDirectory();

  Future<Directory> _resolveRootDirectory() async {
    if (_rootDirectory case final directory?) return directory();
    final support = await _supportDirectory();
    return Directory.fromUri(support.uri.resolve(
      '${PluginInstallationStateCodec.directoryName}/',
    ));
  }

  /// 旧安装集合与覆盖只在首次迁移时读取，不再作为当前安装权威。
  Future<Directory> _resolveLegacyDirectory() async {
    if (_legacyDirectory case final directory?) return directory();
    final documents = await _documentsDirectory();
    return Directory.fromUri(documents.uri.resolve('$appStateDirectoryName/'));
  }

  Future<Map<String, bool>> loadOverrides({bool Function()? isCurrent}) =>
      _serialized(() async {
        _checkCurrent(isCurrent);
        final root = await rootDirectory;
        await _checkDirectory(root);
        final file = File.fromUri(root.uri.resolve(
          PluginInstallationStateCodec.overridesFilename,
        ));
        if (await _regularFile(file)) {
          return PluginInstallationStateCodec.decodeOverrides(
            await _readLimited(file),
          );
        }
        final legacyRoot = await legacyDirectory;
        await _checkDirectory(legacyRoot, allowMissing: true);
        final legacy = File.fromUri(legacyRoot.uri.resolve(
          PluginInstallationStateCodec.legacyOverridesFilename,
        ));
        final values = await _regularFile(legacy)
            ? PluginInstallationStateCodec.decodeOverrides(
                await _readLimited(legacy),
              )
            : const <String, bool>{};
        await _write(root, values, isCurrent);
        return values;
      });

  Future<void> saveOverrides(
    Map<String, bool> overrides, {
    bool Function()? isCurrent,
  }) => _serialized(() async {
    final root = await rootDirectory;
    await _checkDirectory(root);
    await _write(root, overrides, isCurrent);
  });

  Future<void> _write(
    Directory root,
    Map<String, bool> overrides,
    bool Function()? isCurrent,
  ) async {
    final bytes = PluginInstallationStateCodec.encodeOverrides(overrides);
    _checkCurrent(isCurrent);
    final target = File.fromUri(root.uri.resolve(
      PluginInstallationStateCodec.overridesFilename,
    ));
    await _regularFile(target);
    final staging = await root.createTemp('.plugin-overrides-');
    try {
      final pending = File.fromUri(staging.uri.resolve(
        PluginInstallationStateCodec.overridesFilename,
      ));
      await pending.writeAsBytes(bytes, flush: true);
      _checkCurrent(isCurrent);
      await pending.rename(target.path);
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // 已提交覆盖不受暂存目录清理失败影响。
      }
    }
  }
}

Future<List<int>> _readLimited(File file) async {
  const maxBytes = PluginInstallationStateCodec.maxBytes;
  final bytes = await file.readAsBytes();
  if (bytes.length > maxBytes) _fail();
  return bytes;
}

Future<bool> _regularFile(File file) async {
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return false;
  if (type != FileSystemEntityType.file) _fail();
  return true;
}

Future<void> _checkDirectory(Directory root, {bool allowMissing = false}) async {
  var type = await FileSystemEntity.type(root.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    if (allowMissing) return;
    await root.create(recursive: true);
    type = await FileSystemEntity.type(root.path, followLinks: false);
  }
  if (type != FileSystemEntityType.directory) _fail();
}

void _checkCurrent(bool Function()? isCurrent) {
  if (isCurrent != null && !isCurrent()) {
    throw const PluginPackageException('stale', '插件操作已失效，请重试');
  }
}

Never _fail() => throw const PluginPackageException('storage', '插件启用偏好无效，请重试');
