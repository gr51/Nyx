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
import 'plugin_version_index.dart';

typedef PluginPrivateDirectory = Future<Directory> Function();

final class PluginPackageStorage {
  PluginPackageStorage({
    PluginPrivateDirectory? privateDirectory,
    this.maxBytes = 128 * 1024 * 1024,
    this.maxInstalled = 64,
  }) : _privateDirectory = privateDirectory ?? getApplicationSupportDirectory;
  static const directoryName = 'plugins-v1';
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
    final supportType = await FileSystemEntity.type(
      support.path,
      followLinks: false,
    );
    if (supportType == FileSystemEntityType.notFound && create) {
      await support.create(recursive: true);
    } else if (supportType == FileSystemEntityType.notFound) {
      return Directory('${support.path}/$directoryName');
    } else if (supportType != FileSystemEntityType.directory) {
      _fail('storage', '插件私有目录不安全');
    }
    if (await FileSystemEntity.type(support.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      _fail('storage', '插件私有目录不安全');
    }
    final supportCanonical = await support.resolveSymbolicLinks();
    final root = Directory('${support.path}/$directoryName');
    await _directory(root, create: create);
    if (await FileSystemEntity.type(root.path, followLinks: false) ==
        FileSystemEntityType.directory) {
      await _assertWithinSupport(root.path, supportCanonical);
    }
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
      if (_isStaging(id)) {
        await _treeBytes(idEntity);
        continue;
      }
      if (!PluginManifestCodec.validId(id)) _fail('storage', '插件目录含未知条目');
      final idDirectory = Directory(idEntity.path);
      await _directory(idDirectory, create: false);
      final index = await _versionIndex(idDirectory);
      final versions = <String, PluginInstallation>{};
      await for (final versionEntity in idDirectory.list(followLinks: false)) {
        final digest = _basename(versionEntity.path);
        if (digest == PluginVersionIndex.filename) continue;
        if (_isStaging(digest)) {
          await _treeBytes(versionEntity);
          continue;
        }
        if (!PluginManifestCodec.validDigest(digest)) {
          _fail('storage', '插件版本目录无效');
        }
        final version = Directory(versionEntity.path);
        await _directory(version, create: false);
        await _treeBytes(versionEntity);
        // 进程退出时可能留下尚未发布或等待清理的版本。
        if (index != null && !index.retained.contains(digest)) continue;
        final receipt = await _receipt(version);
        if (receipt.installation.manifest.id != id ||
            receipt.installation.digest != digest) {
          _fail('storage', '插件安装记录身份不匹配');
        }
        for (final path in receipt.hashes.keys) {
          await _regularFile(File('${versionEntity.path}/$path'));
        }
        versions[digest] = receipt.installation;
      }
      if (index == null) {
        if (versions.length > 1) _fail('storage', '插件版本目录无效');
        result.addAll(versions.values);
      } else {
        if (!versions.keys.toSet().containsAll(index.retained)) {
          _fail('storage', '插件版本索引引用的文件缺失');
        }
        result.add(versions[index.active]!);
      }
    }
    result.sort((a, b) => a.manifest.name.compareTo(b.manifest.name));
    return List.unmodifiable(result);
  }

  Future<PluginVersionIndex?> _versionIndex(Directory idDirectory) async {
    final file = File('${idDirectory.path}/${PluginVersionIndex.filename}');
    if (await FileSystemEntity.type(file.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return null;
    }
    return PluginVersionIndex.decode(
      await _readLimited(file, PluginVersionIndex.maxBytes),
    );
  }

  Future<void> _writeVersionIndex(
    Directory idDirectory,
    PluginVersionIndex index,
  ) async {
    final staging = File('${idDirectory.path}/.staging-${_nonce()}');
    try {
      await staging.writeAsBytes(index.encode(), flush: true);
      await staging.rename(
        '${idDirectory.path}/${PluginVersionIndex.filename}',
      );
    } finally {
      await _clean(staging);
    }
  }

  Future<PluginInstallation> readInstalledVersion(String id, String digest) =>
      _readVersion(id, digest, (version, receipt) async => receipt.installation);

  Future<List<int>> readFile(
    String id,
    String digest,
    String relativePath,
  ) async {
    PluginManifestCodec.checkPath(relativePath);
    // 单文件读取面向当前发布版；会话冻结的保留版只经运行时整包读取。
    return await _readVersion(
      id,
      digest,
      currentOnly: true,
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
    action, {
    bool currentOnly = false,
  }) async {
    if (!PluginManifestCodec.validId(id) ||
        !PluginManifestCodec.validDigest(digest)) {
      _fail('path', '插件身份无效');
    }
    try {
      final root = await _root(create: false);
      if (!await root.exists()) _fail('conflict', '插件版本未安装');
      return await _locked(root, () async {
        final matching = (await _list(root))
            .where((item) => item.manifest.id == id);
        if (matching.isEmpty) _fail('conflict', '插件版本未安装或已失效');
        final idDirectory = Directory('${root.path}/$id');
        final index = await _versionIndex(idDirectory);
        // 安装列表只展示当前版，读取仍按调用方摘要选择已发布的保留版本。
        final retained = currentOnly
            ? {matching.single.digest}
            : index?.retained ?? {matching.single.digest};
        if (!retained.contains(digest)) {
          _fail('conflict', '插件版本未安装或已失效');
        }
        final version = Directory('${idDirectory.path}/$digest');
        final receipt = await _receipt(version);
        if (receipt.installation.manifest.id != id ||
            receipt.installation.digest != digest) {
          _fail('storage', '插件安装记录身份不匹配');
        }
        return action(version, receipt);
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法读取插件包内文件');
    }
  }

  Future<PluginInstallationReceipt> _receipt(Directory version) async {
    final receipt = PluginInstallationReceiptCodec.decode(
      await _readLimited(
        File('${version.path}/.installation.json'),
        PluginInstallationReceiptCodec.maxBytes,
      ),
    );
    final installation = receipt.installation;
    if (!PluginApi.supportedCapabilitiesForAbi(
      installation.manifest.abiVersion,
    ).containsAll(installation.grantedCapabilities)) {
      _fail('storage', '插件授权记录无效');
    }
    return receipt;
  }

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
    @Deprecated('安装即授予全部声明能力') Set<PluginCapability>? grants,
    String? expectedDigest,
    bool upgrade = false,
  }) async {
    try {
      if (!PluginManifestCodec.validId(package.manifest.id) ||
          !PluginManifestCodec.validDigest(package.digest)) {
        _fail('path', '插件身份无效');
      }
      if (!PluginApi.supportedCapabilitiesForAbi(
        package.manifest.abiVersion,
      ).containsAll(package.manifest.capabilities)) {
        _fail('capability', '插件声明了不支持的能力');
      }
      // 显式授权必须与清单声明精确一致；缺失、额外与等量替换均在写入前拒绝。
      if (grants != null &&
          (grants.length != package.manifest.capabilities.length ||
              !grants.containsAll(package.manifest.capabilities))) {
        _fail('capability', '插件授权与清单声明不一致');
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
          if (!upgrade) _fail('conflict', '同 ID 插件已安装，请明确确认升级');
        } else if (installed.length >= maxInstalled) {
          _fail('capacity', '已安装插件数量已达上限');
        }
        final record = PluginInstallation(
          manifest: package.manifest,
          digest: package.digest,
          installedAt: DateTime.now().toUtc(),
          grantedCapabilities: package.manifest.capabilities,
        );
        final receipt = PluginInstallationReceiptCodec.encode(record, package);
        if (receipt.length > PluginInstallationReceiptCodec.maxBytes) {
          _fail('size', '插件安装记录过大');
        }
        final idDirectory = Directory('${root.path}/${package.manifest.id}');
        final index = existing == null
            ? null
            : await _versionIndex(idDirectory);
        if (index != null) await _prune(idDirectory, index);
        final nextIndex = existing == null
            ? null
            : PluginVersionIndex(package.digest, existing.digest);
        final target = '${idDirectory.path}/${package.digest}';
        if (index?.previous == package.digest) {
          // 重选保留的上一版时先验证文件，不发布被篡改的保留内容。
          final retained = Directory(target);
          final saved = await _receipt(retained);
          if (saved.hashes.length != package.files.length) {
            _fail('integrity', '保留的插件文件已变化');
          }
          for (final entry in package.files.entries) {
            await _indexedFile(
              retained,
              saved,
              entry.key,
              _fileLimit(entry.key),
            );
            if (saved.hashes[entry.key] !=
                sha256.convert(entry.value).toString()) {
              _fail('integrity', '保留的插件文件已变化');
            }
          }
          await _writeVersionIndex(idDirectory, nextIndex!);
          return saved.installation;
        }
        if (await _treeBytes(root) +
                package.uncompressedBytes +
                receipt.length +
                (existing == null ? 0 : 2 * PluginVersionIndex.maxBytes) >
            maxBytes) {
          _fail('capacity', '插件存储容量已达上限');
        }
        await _directory(idDirectory, create: true);
        final staging = Directory('${idDirectory.path}/.staging-${_nonce()}');
        await staging.create();
        Directory? unpublished;
        try {
          for (final entry in package.files.entries) {
            PluginManifestCodec.checkPath(entry.key);
            final file = File('${staging.path}/${entry.key}');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(entry.value, flush: true);
          }
          await File('${staging.path}/.installation.json')
              .writeAsBytes(receipt, flush: true);
          if (nextIndex != null && index == null) {
            // 旧单版本格式先落一份等价索引，升级中断仍可打开旧版本。
            await _writeVersionIndex(
              idDirectory,
              PluginVersionIndex(existing!.digest),
            );
          }
          if (await FileSystemEntity.type(target, followLinks: false) !=
              FileSystemEntityType.notFound) {
            _fail('conflict', '插件目标版本已存在');
          }
          unpublished = await staging.rename(target);
          if (nextIndex != null) {
            // 单独发布索引；索引切换前新目录不会出现在安装列表。
            await _writeVersionIndex(idDirectory, nextIndex);
          }
          unpublished = null;
          if (nextIndex != null) await _prune(idDirectory, nextIndex);
        } finally {
          await _clean(staging);
          if (unpublished != null) await _clean(unpublished);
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
        final directory = Directory('${root.path}/$id');
        // 先原子撤销发布再清理；异常留下的 staging 计入容量但不会作为已安装版本。
        final retired = await directory.rename(
          '${root.path}/.staging-${_nonce()}',
        );
        await _clean(retired);
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法卸载插件，请重试');
    }
  }

  Future<void> _prune(Directory directory, PluginVersionIndex index) async {
    // 清理失败不影响已发布版本，也不把成功的升级报告成失败。
    try {
      await for (final entry in directory.list(followLinks: false)) {
        final name = _basename(entry.path);
        if (_isStaging(name) ||
            (PluginManifestCodec.validDigest(name) &&
                !index.retained.contains(name))) {
          await _clean(entry);
        }
      }
    } on FileSystemException {
      // 未清理目录仍计入存储配额。
    }
  }

  bool _isStaging(String name) =>
      RegExp(r'^\.staging-[0-9a-f]{32}$').hasMatch(name);

  Future<void> _clean(FileSystemEntity entity) async {
    try {
      await entity.delete(recursive: true);
    } on FileSystemException {
      // 未清理目录仍计入存储配额。
    }
  }

  Future<int> _treeBytes(FileSystemEntity entity) async {
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await _assertWithinSupport(entity.path);
      return File(entity.path).length();
    }
    if (type != FileSystemEntityType.directory) _fail('link', '插件目录不允许链接或特殊文件');
    await _assertWithinSupport(entity.path);
    var count = 0;
    await for (final child in Directory(entity.path).list(followLinks: false)) {
      count += await _treeBytes(child);
    }
    return count;
  }

  Future<void> _directory(Directory directory, {required bool create}) async {
    var type = await FileSystemEntity.type(directory.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (!create) return;
      await directory.create(recursive: true);
      type = await FileSystemEntity.type(directory.path, followLinks: false);
    }
    if (type != FileSystemEntityType.directory) _fail('link', '插件目录不允许链接或特殊文件');
    await _assertWithinSupport(directory.path);
  }

  Future<void> _regularFile(File file, {bool allowMissing = false}) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        !(allowMissing && type == FileSystemEntityType.notFound)) {
      _fail('link', '插件文件不允许链接或特殊文件');
    }
    if (type == FileSystemEntityType.file) {
      await _assertWithinSupport(file.path);
    }
  }

  Future<void> _assertWithinSupport(
    String path, [
    String? canonicalSupport,
  ]) async {
    final support = (await _privateDirectory()).absolute;
    if (await FileSystemEntity.type(support.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      _fail('storage', '插件私有目录不安全');
    }
    final boundary = canonicalSupport ?? await support.resolveSymbolicLinks();
    final type = await FileSystemEntity.type(path, followLinks: false);
    final canonicalPath = type == FileSystemEntityType.directory
        ? await Directory(path).resolveSymbolicLinks()
        : await File(path).resolveSymbolicLinks();
    final separator = Platform.pathSeparator;
    final root = boundary.endsWith(separator)
        ? boundary
        : '$boundary$separator';
    final candidate = Platform.isWindows
        ? canonicalPath.toLowerCase()
        : canonicalPath;
    final normalizedRoot = Platform.isWindows ? root.toLowerCase() : root;
    if (!candidate.startsWith(normalizedRoot)) {
      _fail('link', '插件目录不允许链接或特殊文件');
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
