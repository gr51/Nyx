// 定义背景图片导入、读取、工坊默认与可选私有目录的存储契约。
import 'dart:typed_data';

import '../models/background_image.dart';

abstract interface class BackgroundImageRepository {
  Future<BackgroundImageRef?> pickImage();
  Future<Uint8List> loadImage(BackgroundImageRef asset);
  Future<BackgroundImageSelection> loadDefault();
  Future<void> saveDefault(BackgroundImageSelection selection);
}

/// 可选能力：仅列举现有托管背景引用，不返回路径或图片数据。
abstract interface class BackgroundImageCatalog
    implements BackgroundImageRepository {
  Future<BackgroundImageCatalogSnapshot> listImages();
}

final class BackgroundImageCatalogSnapshot {
  const BackgroundImageCatalogSnapshot({
    this.assets = const [],
    this.truncated = false,
  });

  final List<BackgroundImageRef> assets;
  final bool truncated;
}
