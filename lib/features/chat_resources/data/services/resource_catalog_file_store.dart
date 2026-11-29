// 将目录文件 IO 限制在文档目录中，以有界读取和同目录原子重命名发布。
import 'dart:io';
import 'dart:typed_data';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_catalog_mapper.dart';
import 'resource_catalog_work.dart';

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

  Future<({int length, int modifiedMicros})?> stat(Directory directory) async {
    final type = await _type(directory, fileName);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
    final file = File.fromUri(directory.uri.resolve(fileName));
    final info = await file.stat();
    return (
      length: info.size,
      modifiedMicros: info.modified.microsecondsSinceEpoch,
    );
  }

  Future<void> publish(
    Directory directory,
    Uint8List? expectedBytes,
    Uint8List nextBytes,
  ) async {
    if (nextBytes.length > ResourceCatalogMapper.maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    await _checkDirectory(directory);
    final pending = File.fromUri(
      directory.uri.resolve('.pending-resources-${newOpaqueId()}.tmp'),
    );
    await pending.create(exclusive: true);
    await pending.writeAsBytes(nextBytes, flush: true);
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
    await pending.rename(File.fromUri(directory.uri.resolve(fileName)).path);
  }
}
