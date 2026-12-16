// 定义图像生成统一请求、参考图输入、生成结果与错误类型。
import 'dart:typed_data';

import 'image_generation_protocol.dart';

final class ImageReferenceInput {
  const ImageReferenceInput({
    required this.characterName,
    required this.bytes,
    this.mimeType = 'image/jpeg',
    this.appearanceHint = '',
  });

  final String characterName;
  final Uint8List bytes;
  final String mimeType;
  final String appearanceHint;
}

final class ImageGenerationRequest {
  const ImageGenerationRequest({
    required this.prompt,
    this.negativePrompt = '',
    this.aspectRatio = ImageAspectRatio.portrait34,
    this.references = const [],
    this.seed,
  });

  final String prompt;
  final String negativePrompt;
  final ImageAspectRatio aspectRatio;
  final List<ImageReferenceInput> references;
  final int? seed;
}

final class ImageGenerationResult {
  const ImageGenerationResult({
    required this.bytes,
    this.mimeType = 'image/png',
    this.revisedPrompt,
    this.seed,
  });

  final Uint8List bytes;
  final String mimeType;
  final String? revisedPrompt;
  final int? seed;
}

enum ImageGenerationFailureKind {
  notConfigured,
  unauthorized,
  rateLimited,
  network,
  invalidRequest,
  invalidResponse,
  cancelled,
  unknown,
}

final class ImageGenerationFailure implements Exception {
  const ImageGenerationFailure(this.kind, this.message);

  final ImageGenerationFailureKind kind;
  final String message;

  @override
  String toString() => 'ImageGenerationFailure($kind): $message';
}
