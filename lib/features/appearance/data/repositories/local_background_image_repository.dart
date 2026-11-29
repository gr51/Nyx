// 协调受限选图、私有背景目录与独立工坊默认文档，不写入任何会话。
import 'dart:typed_data';

import 'package:nyx/core/platform/bounded_raster_image.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../../domain/models/background_image.dart';
import '../../domain/repositories/background_image_repository.dart';
import '../services/background_image_mapper.dart';
import '../services/background_image_store.dart';

final class LocalBackgroundImageRepository
    implements BackgroundImageCatalog {
  const LocalBackgroundImageRepository({
    this.pick = pickLocalDocument,
    this.store = const BackgroundImageStore(),
    this.document = const AtomicDocumentFile(
      fileName: fileName,
      maxBytes: BackgroundImageMapper.maxDocumentBytes,
    ),
  });
  static const fileName = 'nyx-background-image.json';
  final PickLocalDocument pick;
  final BackgroundImageStore store;
  final AtomicDocumentFile document;
  @override
  Future<BackgroundImageRef?> pickImage() async {
    Uint8List? bytes;
    try {
      bytes = await pick(
        extensions: ['png', 'jpg', 'jpeg'],
        maxBytes: BoundedRasterImage.maxBytes,
      );
    } on LocalDocumentTooLarge {
      throw const BackgroundImageException(BackgroundImageIssue.tooLarge);
    } catch (_) {
      throw const BackgroundImageException(BackgroundImageIssue.unavailable);
    }
    if (bytes == null) return null;
    try {
      return await store.importImage(bytes);
    } on RasterImageTooLarge {
      throw const BackgroundImageException(BackgroundImageIssue.tooLarge);
    } on InvalidRasterImage {
      throw const BackgroundImageException(BackgroundImageIssue.invalidImage);
    } catch (_) {
      throw const BackgroundImageException(BackgroundImageIssue.storage);
    }
  }

  @override
  Future<BackgroundImageCatalogSnapshot> listImages() => store.listImages();

  @override
  Future<Uint8List> loadImage(BackgroundImageRef asset) => store.read(asset);
  @override
  Future<BackgroundImageSelection> loadDefault() async =>
      BackgroundImageMapper.decodeDefault(await document.read());
  @override
  Future<void> saveDefault(BackgroundImageSelection selection) =>
      document.exclusive(() async {
        final previous = await document.read();
        BackgroundImageMapper.decodeDefault(previous);
        if (selection.asset case final asset?) await store.read(asset);
        // 清除只写空引用；背景资产仍可供会话覆盖和备份使用。
        await document.replace(
          expected: previous,
          next: BackgroundImageMapper.encodeDefault(selection),
        );
      });
}
