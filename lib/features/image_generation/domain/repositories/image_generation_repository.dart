// 定义图像生成配置仓储、后端适配器契约与会话视觉演员表持久化接口。
import 'dart:typed_data';

import '../models/image_generation_config.dart';
import '../models/image_generation_request.dart';
import '../models/session_visual_cast.dart';

abstract interface class ImageGenerationConfigRepository {
  Future<ImageGenerationConfiguration> load();
  Future<void> save(ImageGenerationConfiguration configuration);
}

abstract interface class ImageGenerationAdapter {
  Future<ImageGenerationResult> generate({
    required ImageGenerationProfile profile,
    required ImageGenerationRequest request,
  });
}

abstract interface class SessionVisualRepository {
  Future<SessionVisualState> load(String sessionId);
  Future<void> save(SessionVisualState state);
  Future<String> saveImageBytes(Uint8List bytes);
  Future<Uint8List?> readImageBytes(String relativePath);
  Future<void> deleteSession(String sessionId);
}

abstract interface class SessionVisualImageCleanup {
  Future<bool> deleteImageIfUnreferenced(
    String relativePath, {
    required bool Function() inUse,
  });
}
