// 将已校验插件原子发布到固定私有版本目录并限制容量、链接与覆盖行为。
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/plugin_capability.dart';
import '../../domain/models/plugin_package.dart';
import 'plugin_archive_validator.dart';
import 'plugin_installation_receipt.dart';
import 'plugin_manifest_codec.dart';

typedef PluginPrivateDirectory = Future<Directory> Function();

final class PluginPackageStorage {
  PluginPackageStorage({
    PluginPrivateDirectory? privateDirectory,
    this.maxBytes = 128 * 1024 * 1024,
    this.maxInstalled = 64,
  }) : _privateDirectory = privateDirectory ?? getApplicationSupportDirectory;
  final PluginPrivateDirectory _privateDirectory;
  final int maxBytes;
  final int maxInstalled;
  static final _queues = <String, Future<void>>{};

  /// Call only after plugin installation and removal scheduling is stopped.
  static Future<void> drainWrites() async {
    while (_queues.isNotEmpty) {
      await Future.wait(_queues.values.toList());
    }
  }

  Future<Directory> _root({required bool create}) async {
    final support = (await _privateDirectory()).absolute;
    // 父目录只来自平台私有目录服务或测试 fake，不接受插件提供的路径。
    final ancestors = <Directory>[];
    var cursor = support;
    while (cursor.parent.path != cursor.path) {
      ancestors.add(cursor);
      cursor = cursor.parent;
    }
    for (final ancestor in ancestors.reversed) {
      final type = await FileSystemEntity.type(
        ancestor.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.directory) {
        _fail('storage', '插件私有目录不安全');
      }
    }
    final root = Directory('${support.path}/plugins-v1');
    await _directory(root, create: create);
    return root;
  }

  Future<List<PluginInstallation>> listInstalled() async {
    try {
      final root = await _root(create: false);
      if (!await root.exists()) return [];
      return await _locked(root, () => _list(root));
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法读取插件目录');
    }
  }

  Future<T> _locked<T>(Directory root, Future<T> Function() action) async {
    final key = root.absolute.path.toLowerCase();
    final previous = _queues[key] ?? Future<void>.value();
    final done = Completer<void>();
    _queues[key] = done.future;
    await previous;
    RandomAccessFile? handle;
    try {
      final lock = File('${root.path}/.lock');
      await _regularFile(lock, allowMissing: true);
      handle = await lock.open(mode: FileMode.append);
      await handle.lock(FileLock.blockingExclusive);
      return await action();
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

  Future<List<PluginInstallation>> _list(Directory root) async {
    final result = <PluginInstallation>[];
    await for (final idEntity in root.list(followLinks: false)) {
      final id = _basename(idEntity.path);
      if (id == '.lock') continue;
      if (!PluginManifestCodec.validId(id)) _fail('storage', '插件目录含未知条目');
      final idDirectory = Directory(idEntity.path);
      await _directory(idDirectory, create: false);
      PluginInstallation? installed;
      await for (final versionEntity in idDirectory.list(followLinks: false)) {
        final digest = _basename(versionEntity.path);
        if (digest.startsWith('.staging-')) {
          await _treeBytes(versionEntity);
          continue;
        }
        if (!PluginManifestCodec.validDigest(digest) || installed != null) {
          _fail('storage', '插件版本目录无效');
        }
        await _directory(Directory(versionEntity.path), create: false);
        final receipt = await _receipt(Directory(versionEntity.path));
        if (receipt.installation.manifest.id != id ||
            receipt.installation.digest != digest) {
          _fail('storage', '插件安装记录身份不匹配');
        }
        await _treeBytes(versionEntity);
        for (final path in receipt.hashes.keys) {
          await _regularFile(File('${versionEntity.path}/$path'));
        }
        installed = receipt.installation;
      }
      if (installed != null) result.add(installed);
    }
    result.sort((a, b) => a.manifest.name.compareTo(b.manifest.name));
    return List.unmodifiable(result);
  }

  Future<List<int>> readFile(
    String id,
    String digest,
    String relativePath,
  ) async {
    PluginManifestCodec.checkPath(relativePath);
    return await _readVersion(
      id,
      digest,
      (version, receipt) => _indexedFile(
        version,
        receipt,
        relativePath,
        _fileLimit(relativePath),
      ),
    );
  }

  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest) =>
      _readVersion(id, digest, (version, receipt) async {
        const limits = PluginPackageLimits();
        var total = 0;
        var js = 0;
        var css = 0;
        final result = <String, List<int>>{};
        for (final path in receipt.hashes.keys) {
          final lower = path.toLowerCase();
          var limit = limits.totalBytes - total;
          if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
            limit = min(limit, limits.jsBytes - js);
          }
          if (lower.endsWith('.css')) limit = min(limit, limits.cssBytes - css);
          final bytes = await _indexedFile(version, receipt, path, limit);
          total += bytes.length;
          if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
            js += bytes.length;
          }
          if (lower.endsWith('.css')) css += bytes.length;
          result[path] = bytes;
        }
        return Map<String, List<int>>.unmodifiable(result);
      });

  Future<T> _readVersion<T>(
    String id,
    String digest,
    Future<T> Function(Directory version, PluginInstallationReceipt receipt)
    action,
  ) async {
    if (!PluginManifestCodec.validId(id) ||
        !PluginManifestCodec.validDigest(digest)) {
      _fail('path', '插件身份无效');
    }
    try {
      final root = await _root(create: false);
      if (!await root.exists()) _fail('conflict', '插件版本未安装');
      return await _locked(root, () async {
        final matching = (await _list(root))
            .where((item) => item.manifest.id == id && item.digest == digest);
        if (matching.isEmpty) _fail('conflict', '插件版本未安装或已失效');
        final version = Directory('${root.path}/$id/$digest');
        return action(version, await _receipt(version));
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法读取插件包内文件');
    }
  }

  Future<PluginInstallationReceipt> _receipt(Directory version) async =>
      PluginInstallationReceiptCodec.decode(
        await _readLimited(
          File('${version.path}/.installation.json'),
          PluginInstallationReceiptCodec.maxBytes,
        ),
      );

  int _fileLimit(String path) {
    const limits = PluginPackageLimits();
    final lower = path.toLowerCase();
    if (lower.endsWith('.js') || lower.endsWith('.mjs')) return limits.jsBytes;
    if (lower.endsWith('.css')) return limits.cssBytes;
    return limits.totalBytes;
  }

  Future<List<int>> _indexedFile(
    Directory version,
    PluginInstallationReceipt receipt,
    String path,
    int limit,
  ) async {
    PluginManifestCodec.checkPath(path);
    final expected = receipt.hashes[path];
    if (expected == null) _fail('path', '文件不在已验证插件索引中');
    final bytes = await _readLimited(File('${version.path}/$path'), limit);
    if (sha256.convert(bytes).toString() != expected) {
      _fail('integrity', '插件文件已变化，请重新安装');
    }
    return bytes.asUnmodifiableView();
  }

  Future<Uint8List> _readLimited(File file, int limit) async {
    await _regularFile(file);
    if (limit < 0 || await file.length() > limit) _fail('size', '插件文件大小超限');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (chunk.length > limit - bytes.length) _fail('size', '插件文件大小超限');
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<PluginInstallation> publish(
    ValidatedPluginPackage package, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  }) async {
    try {
      if (!PluginManifestCodec.validId(package.manifest.id) ||
          !PluginManifestCodec.validDigest(package.digest)) {
        _fail('path', '插件身份无效');
      }
      if (grants.length != package.manifest.capabilities.length ||
          !package.manifest.capabilities.containsAll(grants) ||
          !PluginApi.supportedCapabilities.containsAll(grants)) {
        _fail('capability', '插件授权无效');
      }
      final root = await _root(create: true);
      return await _locked(root, () async {
        final installed = await _list(root);
        final sameId = installed.where(
          (item) => item.manifest.id == package.manifest.id,
        );
        final existing = sameId.isEmpty ? null : sameId.single;
        if (existing?.digest != expectedDigest) {
          _fail('conflict', '插件版本已变化，请重新预览');
        }
        if (existing != null) {
          if (existing.digest == package.digest) return existing;
          // 当前批次明确拒绝同 ID 改版覆盖；卸载需旧 digest CAS，之后重新安装。
          _fail('conflict', '同 ID 插件已安装，请先卸载旧版本');
        }
        if (installed.length >= maxInstalled) _fail('capacity', '已安装插件数量已达上限');
        final record = PluginInstallation(
          manifest: package.manifest,
          digest: package.digest,
          installedAt: DateTime.now().toUtc(),
          grantedCapabilities: grants,
        );
        final receipt = PluginInstallationReceiptCodec.encode(record, package);
        if (receipt.length > PluginInstallationReceiptCodec.maxBytes) {
          _fail('size', '插件安装记录过大');
        }
        if (await _treeBytes(root) +
                package.uncompressedBytes +
                receipt.length >
            maxBytes) {
          _fail('capacity', '插件存储容量已达上限');
        }
        final idDirectory = Directory('${root.path}/${package.manifest.id}');
        await _directory(idDirectory, create: true);
        final staging = Directory('${idDirectory.path}/.staging-${_nonce()}');
        await staging.create();
        try {
          for (final entry in package.files.entries) {
            PluginManifestCodec.checkPath(entry.key);
            final file = File('${staging.path}/${entry.key}');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(entry.value, flush: true);
          }
          await File('${staging.path}/.installation.json')
              .writeAsBytes(receipt, flush: true);
          final target = '${idDirectory.path}/${package.digest}';
          if (await FileSystemEntity.type(target, followLinks: false) !=
              FileSystemEntityType.notFound) {
            _fail('conflict', '插件目标版本已存在');
          }
          // 同一文件系统的目录 rename 是唯一发布点，半写入目录不会出现在安装列表。
          await staging.rename(target);
        } finally {
          if (await staging.exists()) await staging.delete(recursive: true);
        }
        return record;
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法写入插件，请检查可用空间后重试');
    }
  }

  Future<void> remove(String id, String expectedDigest) async {
    if (!PluginManifestCodec.validId(id) ||
        !PluginManifestCodec.validDigest(expectedDigest)) {
      _fail('path', '插件身份无效');
    }
    try {
      final root = await _root(create: false);
      if (!await root.exists()) _fail('conflict', '插件已被移除');
      await _locked(root, () async {
        final matches = (await _list(root))
            .where((item) => item.manifest.id == id);
        if (matches.isEmpty || matches.single.digest != expectedDigest) {
          _fail('conflict', '插件版本已变化，请刷新列表');
        }
        final version = Directory('${root.path}/$id/$expectedDigest');
        // 先原子撤销发布再清理；异常留下的 staging 计入容量但不会作为已安装版本。
        final retired = await version.rename(
          '${root.path}/$id/.staging-${_nonce()}',
        );
        await retired.delete(recursive: true);
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法卸载插件，请重试');
    }
  }

  Future<int> _treeBytes(FileSystemEntity entity) async {
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type == FileSystemEntityType.file) return File(entity.path).length();
    if (type != FileSystemEntityType.directory) _fail('link', '插件目录不允许链接或特殊文件');
    var count = 0;
    await for (final child in Directory(entity.path).list(followLinks: false)) {
      count += await _treeBytes(child);
    }
    return count;
  }

  Future<void> _directory(Directory directory, {required bool create}) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      if (create) await directory.create(recursive: true);
      return;
    }
    if (type != FileSystemEntityType.directory) _fail('link', '插件目录不允许链接或特殊文件');
  }

  Future<void> _regularFile(File file, {bool allowMissing = false}) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        !(allowMissing && type == FileSystemEntityType.notFound)) {
      _fail('link', '插件文件不允许链接或特殊文件');
    }
  }

  String _basename(String path) => path.replaceAll('\\', '/').split('/').last;
  String _nonce() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

Never _fail(String code, String message) =>
    throw PluginPackageException(code, message);
