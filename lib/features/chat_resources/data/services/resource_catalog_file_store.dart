// 将目录文件 IO 限制在文档目录中，以有界读取和同目录原子重命名发布。
import 'dart:io';
import 'dart:typed_data';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_catalog_mapper.dart';
import 'resource_catalog_work.dart';

typedef ResourceCatalogFileStat = ({int length, int modifiedMicros});

class ResourceCatalogFileStore {
  const ResourceCatalogFileStore();
  static const fileName = 'chat-resource-catalog.json';

  Future<Directory> documents(Directory directory) async {
    await _checkDirectory(directory);
    return Directory(await directory.resolveSymbolicLinks());
  }

  Future<void> _checkDirectory(Directory directory) async {
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable resource directory');
    }
  }

  Future<FileSystemEntityType> _type(Directory directory, String name) async {
    await _checkDirectory(directory);
    final path = File.fromUri(directory.uri.resolve(name)).path;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.notFound) return type;
    // type() also reports notFound on some access errors. Confirm absence by
    // listing the parent: an unreadable existing record is never an empty one.
    await for (final entity in directory.list(followLinks: false)) {
      if (entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty) == name) {
        throw const FileSystemException('Unreadable resource record');
      }
    }
    return FileSystemEntityType.notFound;
  }

  Future<Uint8List?> read(Directory directory) async {
    final type = await _type(directory, fileName);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    final file = File.fromUri(directory.uri.resolve(fileName));
    if (await file.length() > ResourceCatalogMapper.maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(
      0,
      ResourceCatalogMapper.maxBytes + 1,
    )) {
      bytes.add(chunk);
      if (bytes.length > ResourceCatalogMapper.maxBytes) {
        throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
      }
    }
    return bytes.takeBytes();
  }

  Future<ResourceCatalogFileStat?> stat(Directory directory) async {
    final type = await _type(directory, fileName);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    return _fileStat(
      await File.fromUri(directory.uri.resolve(fileName)).stat(),
    );
  }

  Future<void> publish(
    Directory directory,
    Uint8List? expectedBytes,
    Uint8List nextBytes,
  ) async {
    await _publish(directory, expectedBytes, nextBytes);
  }

  /// [checkCurrent] must synchronously throw to reject the publication.
  Future<ResourceCatalogFileStat?> publishGuarded(
    Directory directory,
    Uint8List? expectedBytes,
    Uint8List nextBytes, {
    required void Function() checkCurrent,
  }) =>
      _publish(directory, expectedBytes, nextBytes, checkCurrent: checkCurrent);

  Future<ResourceCatalogFileStat?> _publish(
    Directory directory,
    Uint8List? expectedBytes,
    Uint8List nextBytes, {
    void Function()? checkCurrent,
  }) async {
    if (nextBytes.length > ResourceCatalogMapper.maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    await _checkDirectory(directory);
    final destination = File.fromUri(directory.uri.resolve(fileName)).path;
    final pending = File.fromUri(
      directory.uri.resolve('.pending-resources-${newOpaqueId()}.tmp'),
    );
    await pending.create(exclusive: true);
    await pending.writeAsBytes(nextBytes, flush: true);
    // 同目录重命名保留文件长度和 mtime；提交成功后不再等待可失败的 stat。
    final stagedInfo = checkCurrent == null ? null : await pending.stat();
    final committedStat =
        stagedInfo != null && stagedInfo.type == FileSystemEntityType.file
        ? _fileStat(stagedInfo)
        : null;
    // Re-read after staging. Never replace newly corrupt/unsupported data, or a
    // valid document edited by an out-of-band writer while IO was in flight.
    final current = await read(directory);
    await checkResourceCatalogPublication(current, expectedBytes);
    await _checkDirectory(directory);
    if (await FileSystemEntity.type(pending.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Invalid pending resource record');
    }
    // Android supports same-directory atomic replacement. Never delete the
    // committed file first, or degrade a failed rename to copy/delete. Retain
    // the pending document on failure; it may be the only recent edit.
    if (checkCurrent == null) {
      await pending.rename(destination);
      return null;
    }
    try {
      checkCurrent();
    } catch (_) {
      // 已撤销的草稿不可作为恢复候选；清理失败也不能掩盖门禁拒绝。
      try {
        await _checkDirectory(directory);
        if (await FileSystemEntity.type(pending.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await pending.delete();
        }
      } catch (_) {
        // 暂存文件从不作为正式目录读取。
      }
      rethrow;
    }
    // 租约只在当前 isolate 有效，最终检查到替换之间不能让出执行权。
    // 仅同步执行一次重命名，所有暂存、核对和校验仍保持异步。
    pending.renameSync(destination);
    return committedStat;
  }

  ResourceCatalogFileStat _fileStat(FileStat info) =>
      (length: info.size, modifiedMicros: info.modified.microsecondsSinceEpoch);
}
