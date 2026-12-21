// 在应用私有目录保存和列举不可变背景资产，不跟随链接或清理会话引用的文件。
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/background_image.dart';
import '../../domain/repositories/background_image_repository.dart';

final class BackgroundImageStore {
  const BackgroundImageStore({
    this.supportDirectory = getApplicationSupportDirectory,
  });

  static const directoryName = 'background-images-v1';
  static const _catalogEntryLimit = 4096;
  static const _assetNameLength = 79; // background- + SHA-256 + .png
  final Future<Directory> Function() supportDirectory;

  Future<Directory?> _root({required bool create}) async {
    final support = await supportDirectory();
    // 检查目录路径时去掉尾分隔符，避免系统将目录链接当作其目标解析。
    final supportPath = support.path.replaceFirst(
      RegExp(Platform.isWindows ? r'[/\\]+$' : r'/+$'),
      '',
    );
    if (await FileSystemEntity.type(supportPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable app storage');
    }
    final root = Directory.fromUri(support.uri.resolve(directoryName));
    var type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (!create) return null;
      await root.create();
      type = await FileSystemEntity.type(root.path, followLinks: false);
    }
    if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid background storage');
    }
    return root;
  }

  Future<BackgroundImageCatalogSnapshot> listImages() async {
    final root = await _root(create: false);
    if (root == null) return const BackgroundImageCatalogSnapshot();

    final assets = <BackgroundImageRef>[];
    var inspected = 0;
    var truncated = false;
    await for (final entity in root.list(recursive: false, followLinks: false)) {
      if (++inspected > _catalogEntryLimit) {
        truncated = true;
        break;
      }
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.length != _assetNameLength) continue;
      try {
        assets.add(BackgroundImageRef(name));
      } on FormatException {
        // 忽略非托管文件；目录枚举不读取或解码图片。
      }
    }
    assets.sort((a, b) => a.id.compareTo(b.id));
    return BackgroundImageCatalogSnapshot(
      assets: List.unmodifiable(assets),
      truncated: truncated,
    );
  }

  AtomicDocumentFile _document(BackgroundImageRef asset, {bool create = false}) =>
      AtomicDocumentFile(
        fileName: asset.id,
        maxBytes: BoundedRasterImage.maxBytes,
        documentsDirectory: () async {
          final root = await _root(create: create);
          if (root == null) {
            throw const FileSystemException('Missing background storage');
          }
          return root;
        },
      );

  Future<BackgroundImageRef> importImage(
    Uint8List source, {
    bool Function()? isCurrent,
  }) async {
    void checkCurrent() {
      if (isCurrent?.call() == false) {
        throw const DocumentWriteCancelledException();
      }
    }

    checkCurrent();
    final bytes = await BoundedRasterImage.normalize(source);
    checkCurrent();
    final asset = BackgroundImageRef('background-${sha256.convert(bytes)}.png');
    final document = _document(asset, create: true);
    await document.exclusive(() async {
      checkCurrent();
      final existing = await document.read();
      checkCurrent();
      if (existing == null) {
        await document.replace(
          expected: null,
          next: bytes,
          isCurrent: isCurrent,
        );
      } else if ('background-${sha256.convert(existing)}.png' != asset.id) {
        await document.replace(
          expected: existing,
          next: bytes,
          isCurrent: isCurrent,
        );
      }
    });
    checkCurrent();
    return asset;
  }

  Future<Uint8List> read(BackgroundImageRef asset) async {
    final bytes = await _document(asset).read();
    if (bytes == null || 'background-${sha256.convert(bytes)}.png' != asset.id) {
      throw const FileSystemException('Missing or damaged background asset');
    }
    await BoundedRasterImage.validatePng(bytes);
    return bytes;
  }
}
