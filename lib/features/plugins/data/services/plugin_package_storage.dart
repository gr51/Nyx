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
import 'plugin_installation_state_codec.dart';
import 'plugin_manifest_codec.dart';
import 'plugin_version_index.dart';

typedef PluginPrivateDirectory = Future<Directory> Function();

final class PluginPackageStorage {
  PluginPackageStorage({
    PluginPrivateDirectory? privateDirectory,
    this.maxBytes,
    this.maxInstalled,
  }) : _privateDirectory = privateDirectory ?? getApplicationSupportDirectory;
  static const directoryName = 'plugins-v1';
  final PluginPrivateDirectory _privateDirectory;
  final int? maxBytes;
  final int? maxInstalled;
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

  /// 播种账本与启用偏好放在包根的同级目录，且跟随注入的私有目录。
  Future<Directory> stateDirectory() async {
    final root = await _root(create: true);
    final state = Directory(
      '${root.parent.path}/${PluginInstallationStateCodec.directoryName}',
    );
    await _directory(state, create: true);
    return state;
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

  /// 当前版和保留版在同一存储锁内读取，通知消费者时不会混合两次提交。
  Future<
    ({
      List<PluginInstallation> installed,
      Map<String, Map<String, PluginInstallation>> retained,
    })
  >
  readInstallationSnapshot() async {
    final root = await _root(create: false);
    if (!await root.exists()) {
      return (
        installed: <PluginInstallation>[],
        retained: <String, Map<String, PluginInstallation>>{},
      );
    }
    return _locked(root, () async {
      final retained = <String, Map<String, PluginInstallation>>{};
      final installed = await _list(root, retained: retained);
      return (
        installed: installed,
        retained: <String, Map<String, PluginInstallation>>{
          for (final entry in retained.entries)
            entry.key: Map<String, PluginInstallation>.unmodifiable(
              entry.value,
            ),
        },
      );
    });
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

  Future<List<PluginInstallation>> _list(
    Directory root, {
    Map<String, Map<String, PluginInstallation>>? retained,
  }) async {
    final result = <PluginInstallation>[];
    await for (final idEntity in root.list(followLinks: false)) {
      final id = _basename(idEntity.path);
      if (id == '.lock') continue;
      if (_isStaging(id)) {
        if (maxBytes != null) await _treeBytes(idEntity);
        continue;
      }
      if (!PluginManifestCodec.validId(id)) _fail('storage', '插件目录含未知条目');
      final idDirectory = Directory(idEntity.path);
      await _directory(idDirectory, create: false);
      var index = await _versionIndex(idDirectory);
      final versions = <String, PluginInstallation>{};
      var unindexedVersions = 0;
      await for (final versionEntity in idDirectory.list(followLinks: false)) {
        final digest = _basename(versionEntity.path);
        if (digest == PluginVersionIndex.filename) continue;
        if (_isStaging(digest)) {
          if (maxBytes != null) await _treeBytes(versionEntity);
          continue;
        }
        if (!PluginManifestCodec.validDigest(digest)) {
          _fail('storage', '插件版本目录无效');
        }
        final version = Directory(versionEntity.path);
        await _directory(version, create: false);
        if (maxBytes != null) await _treeBytes(versionEntity);
        // 进程退出时可能留下尚未发布或等待清理的版本。
        if (index != null && !index.retained.contains(digest)) continue;
        if (index == null) unindexedVersions += 1;
        final receipt = await _receipt(version);
        if (index == null && receipt.requiresVersionIndex) continue;
        if (receipt.installation.manifest.id != id ||
            receipt.installation.digest != digest) {
          _fail('storage', '插件安装记录身份不匹配');
        }
        // 版本目录已做过规范路径边界校验，目录内文件只需按 followLinks: false 拒绝链接与特殊文件。
        final paths = receipt.hashes.keys.toList(growable: false);
        const batchSize = 8;
        for (var start = 0; start < paths.length; start += batchSize) {
          final slice = paths.skip(start).take(batchSize);
          await Future.wait(
            slice.map(
              (path) => _regularFileInVerifiedDir(
                File('${versionEntity.path}/$path'),
              ),
            ),
          );
        }
        versions[digest] = receipt.installation;
      }
      if (index == null) {
        if (versions.isEmpty) continue;
        // 旧版首次安装只有单个版本和无格式标记的收据，读取时保持只读。
        if (unindexedVersions != 1) _fail('storage', '插件版本目录无效');
        index = PluginVersionIndex(versions.keys.single);
      }
      if (!versions.keys.toSet().containsAll(index.retained)) {
        _fail('storage', '插件版本索引引用的文件缺失');
      }
      retained?[id] = Map.unmodifiable(versions);
      result.add(versions[index.active]!);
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
    PluginVersionIndex index, {
    bool Function()? isCurrent,
  }) async {
    final staging = File('${idDirectory.path}/.staging-${_nonce()}');
    try {
      await staging.writeAsBytes(index.encode(), flush: true);
      _checkLease(isCurrent);
      await staging.rename(
        '${idDirectory.path}/${PluginVersionIndex.filename}',
      );
    } finally {
      await _clean(staging, isCurrent: isCurrent);
    }
  }

  Future<PluginInstallation> readInstalledVersion(String id, String digest) =>
      _readVersion(
        id,
        digest,
        (version, receipt) async => receipt.installation,
      );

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
        final paths = receipt.hashes.keys.toList(growable: false);
        final result = <String, List<int>>{};
        const batchSize = 8;
        for (var start = 0; start < paths.length; start += batchSize) {
          final slice = paths.skip(start).take(batchSize).toList(growable: false);
          final loaded = await Future.wait(
            slice.map(
              (path) => _indexedFile(
                version,
                receipt,
                path,
                null,
                verifiedDir: true,
              ),
            ),
          );
          for (var i = 0; i < slice.length; i++) {
            result[slice[i]] = loaded[i];
          }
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
        final idDirectory = Directory('${root.path}/$id');
        if (!await idDirectory.exists()) {
          _fail('conflict', '插件版本未安装或已失效');
        }
        await _directory(idDirectory, create: false);
        final index = await _versionIndex(idDirectory);
        // 安装列表只展示当前版，读取仍按调用方摘要选择已发布的保留版本。
        final Set<String> retained;
        if (index != null) {
          retained = currentOnly ? {index.active} : index.retained;
        } else {
          final matching = (await _list(
            root,
          )).where((item) => item.manifest.id == id);
          if (matching.isEmpty) _fail('conflict', '插件版本未安装或已失效');
          retained = {matching.single.digest};
        }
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
    if (!PluginApi.supportedCapabilitiesForAbi(installation.manifest.abiVersion)
        .containsAll(installation.grantedCapabilities)) {
      _fail('storage', '插件授权记录无效');
    }
    return receipt;
  }

  int? _fileLimit(String path) {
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
    int? limit, {
    bool verifiedDir = false,
  }) async {
    PluginManifestCodec.checkPath(path);
    final expected = receipt.hashes[path];
    if (expected == null) _fail('path', '文件不在已验证插件索引中');
    final bytes = await _readLimited(
      File('${version.path}/$path'),
      limit,
      verifiedDir: verifiedDir,
    );
    if (sha256.convert(bytes).toString() != expected) {
      _fail('integrity', '插件文件已变化，请重新安装');
    }
    return bytes.asUnmodifiableView();
  }

  Future<Uint8List> _readLimited(
    File file,
    int? limit, {
    bool verifiedDir = false,
  }) async {
    if (verifiedDir) {
      await _regularFileInVerifiedDir(file);
    } else {
      await _regularFile(file);
    }
    if (limit != null && (limit < 0 || await file.length() > limit)) {
      _fail('size', '插件文件大小超限');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (limit != null && chunk.length > limit - bytes.length) {
        _fail('size', '插件文件大小超限');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<PluginInstallation> publish(
    ValidatedPluginPackage package, {
    String? expectedDigest,
    bool upgrade = false,
    bool reinstall = false,
    PluginSource source = PluginSource.externalPackage,
    bool Function()? isCurrent,
  }) async {
    try {
      _checkLease(isCurrent);
      if (!PluginManifestCodec.validId(package.manifest.id) ||
          !PluginManifestCodec.validDigest(package.digest)) {
        _fail('path', '插件身份无效');
      }
      if (!PluginApi.supportedCapabilitiesForAbi(package.manifest.abiVersion)
          .containsAll(package.manifest.capabilities)) {
        _fail('capability', '插件声明了不支持的能力');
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
          _checkLease(isCurrent);
          if (existing.digest != package.digest && !upgrade) {
            _fail('conflict', '同 ID 插件已安装，请明确确认升级');
          }
        } else if (maxInstalled != null && installed.length >= maxInstalled!) {
          _fail('capacity', '已安装插件数量已达上限');
        }
        final idDirectory = Directory('${root.path}/${package.manifest.id}');
        var index = await _versionIndex(idDirectory);
        if (existing != null && index == null) {
          // 升级前先提交旧版索引，中断后仍保留原来的合法安装。
          index = PluginVersionIndex(existing.digest);
          await _writeVersionIndex(idDirectory, index, isCurrent: isCurrent);
        }
        if (existing != null &&
            existing.digest == package.digest &&
            !reinstall) {
          return existing;
        }
        final record = PluginInstallation(
          manifest: package.manifest,
          digest: package.digest,
          installedAt: DateTime.now().toUtc(),
          grantedCapabilities: package.manifest.capabilities,
          source: source,
        );
        _checkLease(isCurrent);
        final receipt = PluginInstallationReceiptCodec.encode(record, package);
        if (index != null) {
          await _prune(idDirectory, index, isCurrent: isCurrent);
        } else if (await idDirectory.exists()) {
          // 合法旧安装已补齐索引，此处回收未提交安装留下的目录。
          _checkLease(isCurrent);
          final retired = await idDirectory.rename(
            '${root.path}/.staging-${_nonce()}',
          );
          await _clean(retired, isCurrent: isCurrent);
        }
        if (existing?.digest == package.digest && reinstall) {
          return _reinstall(
            package,
            record,
            receipt,
            root,
            idDirectory,
            isCurrent: isCurrent,
          );
        }
        final nextIndex = PluginVersionIndex(package.digest, existing?.digest);
        final target = '${idDirectory.path}/${package.digest}';
        _checkLease(isCurrent);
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
          await _writeVersionIndex(
            idDirectory,
            nextIndex,
            isCurrent: isCurrent,
          );
          return saved.installation;
        }
        if (maxBytes != null &&
            await _treeBytes(root) +
                    package.uncompressedBytes +
                    receipt.length +
                    2 * PluginVersionIndex.maxBytes >
                maxBytes!) {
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
          if (await FileSystemEntity.type(target, followLinks: false) !=
              FileSystemEntityType.notFound) {
            _fail('conflict', '插件目标版本已存在');
          }
          _checkLease(isCurrent);
          unpublished = await staging.rename(target);
          // 所有安装均以索引发布为提交点，首次安装也不例外。
          await _writeVersionIndex(
            idDirectory,
            nextIndex,
            isCurrent: isCurrent,
          );
          unpublished = null;
          await _prune(idDirectory, nextIndex, isCurrent: isCurrent);
        } finally {
          await _clean(staging, isCurrent: isCurrent);
          if (unpublished != null) {
            await _clean(unpublished, isCurrent: isCurrent);
          }
        }
        return record;
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法写入插件，请检查可用空间后重试');
    }
  }

  Future<PluginInstallation> _reinstall(
    ValidatedPluginPackage package,
    PluginInstallation record,
    List<int> receipt,
    Directory root,
    Directory idDirectory, {
    bool Function()? isCurrent,
  }) async {
    if (maxBytes != null &&
        await _treeBytes(root) + package.uncompressedBytes + receipt.length >
            maxBytes!) {
      _fail('capacity', '插件存储容量已达上限');
    }
    final version = Directory('${idDirectory.path}/${package.digest}');
    final staging = Directory('${idDirectory.path}/.staging-${_nonce()}');
    await staging.create();
    try {
      final files = {...package.files, '.installation.json': receipt};
      for (final entry in files.entries) {
        final pending = File('${staging.path}/${entry.key}');
        await pending.parent.create(recursive: true);
        await pending.writeAsBytes(entry.value, flush: true);
      }
      // 同摘要重装不撤销现有版本；逐文件原子替换同一份已验证内容，收据最后发布。
      for (final path in files.keys) {
        final target = File('${version.path}/$path');
        await _directory(target.parent, create: false);
        await _regularFile(target, allowMissing: true);
        final pending = File('${staging.path}/$path');
        _checkLease(isCurrent);
        await pending.rename(target.path);
      }
      return record;
    } finally {
      await _clean(staging, isCurrent: isCurrent);
    }
  }

  Future<void> remove(
    String id,
    String expectedDigest, {
    bool Function()? isCurrent,
  }) async {
    if (!PluginManifestCodec.validId(id) ||
        !PluginManifestCodec.validDigest(expectedDigest)) {
      _fail('path', '插件身份无效');
    }
    try {
      _checkLease(isCurrent);
      final root = await _root(create: false);
      if (!await root.exists()) _fail('conflict', '插件已被移除');
      await _locked(root, () async {
        final matches = (await _list(root))
            .where((item) => item.manifest.id == id);
        if (matches.isEmpty || matches.single.digest != expectedDigest) {
          _fail('conflict', '插件版本已变化，请刷新列表');
        }
        final directory = Directory('${root.path}/$id');
        _checkLease(isCurrent);
        // 先原子撤销发布再清理；异常留下的 staging 计入容量但不会作为已安装版本。
        final retired = await directory.rename(
          '${root.path}/.staging-${_nonce()}',
        );
        await _clean(retired, isCurrent: isCurrent);
      });
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('storage', '无法卸载插件，请重试');
    }
  }

  Future<void> _prune(
    Directory directory,
    PluginVersionIndex index, {
    bool Function()? isCurrent,
  }) async {
    // 清理失败不影响已发布版本，也不把成功的升级报告成失败。
    try {
      await for (final entry in directory.list(followLinks: false)) {
        final name = _basename(entry.path);
        if (_isStaging(name) ||
            (PluginManifestCodec.validDigest(name) &&
                !index.retained.contains(name))) {
          await _clean(entry, isCurrent: isCurrent);
        }
      }
    } on FileSystemException {
      // 未清理目录仍计入存储配额。
    }
  }

  bool _isStaging(String name) =>
      RegExp(r'^\.staging-[0-9a-f]{32}$').hasMatch(name);

  Future<void> _clean(
    FileSystemEntity entity, {
    bool Function()? isCurrent,
  }) async {
    // 撤权后保留暂存与已撤销目录，下次有权操作再清理，不继续发出删除。
    if (isCurrent != null && !isCurrent()) return;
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

  Future<void> _regularFileInVerifiedDir(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file) {
      _fail('link', '插件文件不允许链接或特殊文件');
    }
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

void _checkLease(bool Function()? isCurrent) {
  if (isCurrent != null && !isCurrent()) {
    throw const PluginPackageException('stale', '插件操作已失效，请重试');
  }
}

Never _fail(String code, String message) =>
    throw PluginPackageException(code, message);
