// 校验静态栅格容器，并在解码时缩小大图后转为独立 PNG。
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

final class InvalidRasterImage implements Exception {
  const InvalidRasterImage();
}

final class RasterImageTooLarge implements Exception {
  const RasterImageTooLarge();
}

abstract final class BoundedRasterImage {
  static const int? maxBytes = null;
  static const maxDimension = 4096;
  static const maxPixels = 12 * 1024 * 1024;
  static const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

  /// 只检查 PNG 容器，可在后台 isolate 调用。
  static void validateStoredPng(Uint8List bytes) {
    _checkByteLength(bytes);
    if (!_hasPngSignature(bytes)) throw const InvalidRasterImage();
    _inspectPng(bytes);
  }

  /// 校验已有 PNG 是否可解码，不重编码或替换其字节。
  static Future<void> validatePng(Uint8List bytes) async {
    validateStoredPng(bytes);
    await _withDecodedImage<void>(bytes, (_) async {}, maxDecodeWidth: 128);
  }

  static Future<Uint8List> normalize(Uint8List bytes) async {
    _checkByteLength(bytes);
    if (_hasPngSignature(bytes)) {
      _inspectPng(bytes);
    } else if (!_hasJpegSignature(bytes)) {
      validateStaticWebP(bytes);
    }
    return _withDecodedImage(bytes, (image) async {
      final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
      if (encoded == null) throw const InvalidRasterImage();
      return encoded.buffer.asUint8List(
        encoded.offsetInBytes,
        encoded.lengthInBytes,
      );
    });
  }

  static Future<T> _withDecodedImage<T>(
    Uint8List bytes,
    Future<T> Function(ui.Image image) useImage, {
    int? maxDecodeWidth,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      _checkDimensions(descriptor.width, descriptor.height);
      final scale = math.min(
        1.0,
        math.min(
          (maxDecodeWidth ?? maxDimension) / descriptor.width,
          math.min(maxDimension / descriptor.height,
              math.sqrt(maxPixels / (descriptor.width * descriptor.height))),
        ),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).floor()),
        targetHeight: math.max(1, (descriptor.height * scale).floor()),
      );
      if (codec.frameCount != 1) throw const InvalidRasterImage();
      image = (await codec.getNextFrame()).image;
      _checkDimensions(image.width, image.height);
      return await useImage(image);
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

  /// 只检查静态 WebP 的 RIFF、单张图像和尺寸，不解码像素。
  static void validateStaticWebP(Uint8List bytes) {
    _checkByteLength(bytes);
    if (bytes.length < 20) throw const InvalidRasterImage();
    final data = ByteData.sublistView(bytes);
    // RIFF <size> WEBP。
    if (data.getUint32(0) != 0x52494646 ||
        data.getUint32(4, Endian.little) != bytes.length - 8 ||
        data.getUint32(8) != 0x57454250) {
      throw const InvalidRasterImage();
    }
    (int, int)? canvas;
    (int, int)? image;
    var sawAlpha = false;
    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final kind = data.getUint32(offset);
      final length = data.getUint32(offset + 4, Endian.little);
      final start = offset + 8;
      final end = start + length;
      final next = end + (length & 1);
      if (next > bytes.length || (next != end && bytes[end] != 0)) {
        throw const InvalidRasterImage();
      }
      switch (kind) {
        case 0x56503858: // VP8X
          if (offset != 12 ||
              length != 10 ||
              (data.getUint32(start) & 0xc3ffffff) != 0) {
            throw const InvalidRasterImage(); // 拒绝动画标志及保留位。
          }
          canvas = (
            1 + _readU24(bytes, start + 4),
            1 + _readU24(bytes, start + 7),
          );
          _checkDimensions(canvas.$1, canvas.$2);
          break;
        case 0x56503820: // VP8
          if (image != null ||
              length <= 10 ||
              (_readU24(bytes, start) & 1) != 0 ||
              _readU24(bytes, start + 3) != 0x2a019d) {
            throw const InvalidRasterImage();
          }
          image = (
            data.getUint16(start + 6, Endian.little),
            data.getUint16(start + 8, Endian.little),
          );
          break;
        case 0x5650384c: // VP8L
          if (image != null || sawAlpha || length <= 5 || bytes[start] != 0x2f) {
            throw const InvalidRasterImage();
          }
          final bits = data.getUint32(start + 1, Endian.little);
          if (bits >>> 29 != 0) throw const InvalidRasterImage();
          image = (1 + (bits & 0x3fff), 1 + ((bits >>> 14) & 0x3fff));
          break;
        case 0x414c5048: // ALPH
          if (canvas == null || image != null || sawAlpha || length <= 1) {
            throw const InvalidRasterImage();
          }
          sawAlpha = true;
          break;
        case 0x49434350: // ICCP
        case 0x45584946: // EXIF
        case 0x584d5020: // XMP
          if (canvas == null) throw const InvalidRasterImage();
          break;
        default:
          throw const InvalidRasterImage(); // 包括 ANIM、ANMF。
      }
      offset = next;
    }
    if (offset != bytes.length || image == null) throw const InvalidRasterImage();
    _checkDimensions(image.$1, image.$2);
    if (canvas != null && canvas != image) throw const InvalidRasterImage();
  }

  static int _readU24(Uint8List bytes, int at) =>
      bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16);

  static bool _hasPngSignature(Uint8List bytes) {
    if (bytes.length < _pngSignature.length) return false;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return false;
    }
    return true;
  }

  static bool _hasJpegSignature(Uint8List bytes) =>
      bytes.length >= 4 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff;

  static void _checkByteLength(Uint8List bytes) {
    if (bytes.isEmpty) throw const InvalidRasterImage();
  }

  static void _checkDimensions(int width, int height) {
    if (width <= 0 || height <= 0) throw const InvalidRasterImage();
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
        _checkDimensions(data.getUint32(offset + 8), data.getUint32(offset + 12));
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
