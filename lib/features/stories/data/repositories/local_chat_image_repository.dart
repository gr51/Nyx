// 在隔离线程压缩 JPEG 并按内容寻址保存在应用私有目录，限制原图大小和解码像素。
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_image_repository.dart';

final class LocalChatImageRepository implements ChatImageRepository {
  const LocalChatImageRepository({this.documentsDirectory = getApplicationDocumentsDirectory});
  final Future<Directory> Function() documentsDirectory;

  @override
  Future<ChatImageAttachment> prepare(Uint8List source) async {
    if (source.isEmpty || source.length > ChatImageAttachment.maxSourceBytes) {
      throw const ChatFailure(ChatFailureKind.imageTooLarge);
    }
    final result = await compute(_prepareJpeg, source);
    final bytes = result.bytes;
    final url = 'chat-media/${sha256.convert(bytes)}.jpg';
    final root = await documentsDirectory();
    final dir = Directory('${root.path}/chat-media');
    await dir.create(recursive: true);
    final target = File('${root.path}/$url');
    if (!await target.exists()) {
      final staging = await dir.createTemp('.image-');
      try {
        final file = File('${staging.path}/image.jpg');
        await file.writeAsBytes(bytes, flush: true);
        if (!await target.exists()) await file.rename(target.path);
      } finally {
        await staging.delete(recursive: true);
      }
    }
    return ChatImageAttachment(url: url, width: result.width,
      height: result.height, byteLength: bytes.length);
  }

  @override
  Future<Uint8List> read(ChatImageAttachment image) async {
    if (!image.isValid) throw const ChatFailure(ChatFailureKind.imageUnavailable);
    final root = await documentsDirectory();
    final file = File('${root.path}/${image.url}');
    if (!await file.exists()) {
      throw const ChatFailure(ChatFailureKind.imageUnavailable);
    }
    final int length;
    final Uint8List bytes;
    try {
      length = await file.length();
      if (length != image.byteLength) {
        throw const ChatFailure(ChatFailureKind.imageUnavailable);
      }
      bytes = await file.readAsBytes();
    } on FileSystemException {
      throw const ChatFailure(ChatFailureKind.imageUnavailable);
    }
    if ('chat-media/${sha256.convert(bytes)}.jpg' != image.url) {
      throw const ChatFailure(ChatFailureKind.imageUnavailable);
    }
    return bytes;
  }

  @override
  Future<List<ChatMessage>> fitRequest(List<ChatMessage> messages, {
    required bool Function(List<ChatMessage>) fits,
  }) async {
    final source = <String, Uint8List>{};
    final current = <String, ChatImageAttachment>{};
    for (final m in messages) {
      for (final image in m.images) {
        if (source.containsKey(image.url)) continue;
        final bytes = image.base64 == null ? await read(image) : base64Decode(image.base64!);
        source[image.url] = bytes;
        current[image.url] = ChatImageAttachment(url: image.url, width: image.width,
          height: image.height, byteLength: bytes.length, base64: base64Encode(bytes));
      }
    }
    List<ChatMessage> build() => [for (final m in messages)
      ChatMessage(role: m.role, content: m.content,
        images: [for (final image in m.images) current[image.url]!])];
    var candidate = build();
    if (fits(candidate)) return candidate;
    // 每一档都从已保存的 85 质量原件重新编码，避免反复压缩产生额外损失。
    for (final quality in [75, 65, 55, 45, 35, 25, 15, 5, 1]) {
      for (final entry in source.entries) {
        final bytes = await compute(_encodeQuality, (bytes: entry.value, quality: quality));
        final previous = current[entry.key]!;
        if (bytes.length >= previous.byteLength) continue;
        current[entry.key] = ChatImageAttachment(url: previous.url,
          width: previous.width, height: previous.height,
          byteLength: bytes.length, base64: base64Encode(bytes));
      }
      candidate = build();
      if (fits(candidate)) return candidate;
    }
    throw const ChatFailure(ChatFailureKind.imageTooLarge);
  }
}

typedef _PreparedJpeg = ({Uint8List bytes, int width, int height});
_PreparedJpeg _prepareJpeg(Uint8List source) {
  try {
    return _prepareJpegUnchecked(source);
  } on ChatFailure {
    rethrow;
  } catch (_) {
    // 第三方解码器对畸形输入可能抛出范围或格式异常，统一按读取失败处理。
    throw const ChatFailure(ChatFailureKind.request);
  }
}

_PreparedJpeg _prepareJpegUnchecked(Uint8List source) {
  final decoder = img.findDecoderForData(source);
  if (decoder is! img.JpegDecoder && decoder is! img.PngDecoder && decoder is! img.WebPDecoder) {
    throw const ChatFailure(ChatFailureKind.request);
  }
  final info = decoder!.startDecode(source);
  if (info == null || info.width <= 0 || info.height <= 0 ||
      info.width * info.height > 40 * 1000 * 1000) {
    throw const ChatFailure(ChatFailureKind.imageTooLarge);
  }
  var image = decoder.decodeFrame(0);
  if (image == null) throw const ChatFailure(ChatFailureKind.request);
  image = img.bakeOrientation(image);
  if (math.max(image.width, image.height) > 1568) {
    image = img.copyResize(image,
      width: image.width >= image.height ? 1568 : null,
      height: image.height > image.width ? 1568 : null,
      interpolation: img.Interpolation.average);
  }
  // 白底合成透明像素；重建像素去除 EXIF、定位与其他原图元数据。
  final clean = img.Image(width: image.width, height: image.height, numChannels: 3);
  img.fill(clean, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(clean, image);
  for (final quality in [85, 75, 65, 55, 45, 35, 25, 15, 5, 1]) {
    final bytes = Uint8List.fromList(img.encodeJpg(clean, quality: quality));
    if (bytes.length <= ChatImageAttachment.maxJpegBytes) {
      return (bytes: bytes, width: clean.width, height: clean.height);
    }
  }
  throw const ChatFailure(ChatFailureKind.imageTooLarge);
}

Uint8List _encodeQuality(({Uint8List bytes, int quality}) input) {
  final decoded = img.decodeJpg(input.bytes);
  if (decoded == null) throw const ChatFailure(ChatFailureKind.request);
  return Uint8List.fromList(img.encodeJpg(decoded, quality: input.quality));
}
