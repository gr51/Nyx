// 在应用私有目录保存不可变背景资产，只解析受限标识并保留旧会话资源。
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/background_image.dart';

final class BackgroundImageStore {
  const BackgroundImageStore({
    this.supportDirectory = getApplicationSupportDirectory,
  });
  final Future<Directory> Function() supportDirectory;
  Future<Directory> _root() async {
    final support = await supportDirectory();
    if (await FileSystemEntity.type(support.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable app storage');
    }
    final root = Directory.fromUri(
      support.uri.resolve('background-images-v1/'),
    );
    if (await FileSystemEntity.type(root.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      await root.create();
    }
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid background storage');
    }
    return root;
  }

  AtomicDocumentFile _document(BackgroundImageRef asset) => AtomicDocumentFile(
    fileName: asset.id,
    maxBytes: BoundedRasterImage.maxBytes,
    documentsDirectory: _root,
  );
  Future<BackgroundImageRef> importImage(Uint8List source) async {
    final bytes = await BoundedRasterImage.normalize(source);
    final asset = BackgroundImageRef('background-${sha256.convert(bytes)}.png');
    final document = _document(asset);
    await document.exclusive(() async {
      final existing = await document.read();
      if (existing == null) {
        await document.replace(expected: null, next: bytes);
      } else if ('background-${sha256.convert(existing)}.png' != asset.id) {
        await document.replace(expected: existing, next: bytes);
      }
    });
    return asset;
  }

  Future<Uint8List> read(BackgroundImageRef asset) async {
    final bytes = await _document(asset).read();
    if (bytes == null || 'background-${sha256.convert(bytes)}.png' != asset.id) {
      throw const FileSystemException('Missing or damaged background asset');
    }
    return BoundedRasterImage.normalize(bytes);
  }
}
