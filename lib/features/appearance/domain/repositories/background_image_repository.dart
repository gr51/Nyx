// 分离背景图片导入、私有资产读取和工坊默认选择的存储契约。
import 'dart:typed_data';

import '../models/background_image.dart';

abstract interface class BackgroundImageRepository {
  Future<BackgroundImageRef?> pickImage();
  Future<Uint8List> loadImage(BackgroundImageRef asset);
  Future<BackgroundImageSelection> loadDefault();
  Future<void> saveDefault(BackgroundImageSelection selection);
}
