// 在原生像素解码前限制静态栅格输入，并重编码为不含外部内容的 PNG。
import 'dart:typed_data';
import 'dart:ui' as ui;

final class InvalidRasterImage implements Exception {
  const InvalidRasterImage();
}

final class RasterImageTooLarge implements Exception {
  const RasterImageTooLarge();
}

abstract final class BoundedRasterImage {
  static const maxBytes = 16 * 1024 * 1024;
  static const maxDimension = 4096;
  static const maxPixels = 12 * 1024 * 1024;
  static const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

  /// Pure container checks for already normalized private PNG assets.
  static void validateStoredPng(Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw const RasterImageTooLarge();
    }
    if (bytes.length < 8 || !List.generate(8, (i) => bytes[i] == _pngSignature[i]).every((v) => v)) {
      throw const InvalidRasterImage();
    }
    _inspectPng(bytes);
  }

  static Future<Uint8List> normalize(Uint8List bytes) async {
    if (bytes.length > maxBytes) {
      throw const RasterImageTooLarge();
    }
    final isPng =
        bytes.length >= 8 &&
        List.generate(8, (i) => bytes[i] == _pngSignature[i]).every((v) => v);
    final isJpeg =
        bytes.length >= 4 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    if (!isPng && !isJpeg) {
      throw const InvalidRasterImage();
    }
    if (isPng) {
      _inspectPng(bytes);
    }
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      _checkDimensions(descriptor.width, descriptor.height);
      codec = await descriptor.instantiateCodec();
      if (codec.frameCount != 1) {
        throw const InvalidRasterImage();
      }
      image = (await codec.getNextFrame()).image;
      _checkDimensions(image.width, image.height);
      final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
      if (encoded == null) {
        throw const InvalidRasterImage();
      }
      if (encoded.lengthInBytes > maxBytes) {
        throw const RasterImageTooLarge();
      }
      return encoded.buffer.asUint8List(
        encoded.offsetInBytes,
        encoded.lengthInBytes,
      );
    } on RasterImageTooLarge {
      rethrow;
    } catch (_) {
      throw const InvalidRasterImage();
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  static void _checkDimensions(int width, int height) {
    if (width <= 0 || height <= 0) {
      throw const InvalidRasterImage();
    }
    if (width > maxDimension ||
        height > maxDimension ||
        width * height > maxPixels) {
      throw const RasterImageTooLarge();
    }
  }

  static void _inspectPng(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    var offset = 8;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      if (length > bytes.length - offset - 12) {
        throw const InvalidRasterImage();
      }
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      if (offset == 8) {
        if (type != 'IHDR' || length != 13) {
          throw const InvalidRasterImage();
        }
        _checkDimensions(
          data.getUint32(offset + 8),
          data.getUint32(offset + 12),
        );
      }
      if (type == 'acTL' || type == 'fcTL' || type == 'fdAT') {
        throw const InvalidRasterImage();
      }
      offset += length + 12;
      if (type == 'IEND') {
        if (length != 0 || offset != bytes.length) {
          throw const InvalidRasterImage();
        }
        return;
      }
    }
    throw const InvalidRasterImage();
  }
}
