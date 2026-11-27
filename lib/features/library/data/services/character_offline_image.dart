// 仅接受被动的静态栅格容器，核对真实格式、帧数及图像尺寸。
import 'dart:typed_data';

import 'package:nyx/core/platform/bounded_raster_image.dart';

import 'png_character_metadata.dart';

const characterOfflineImageExtensions = {'png', 'jpg', 'jpeg', 'webp', 'gif'};

String characterOfflineImageExtension(String path) {
  final dot = path.lastIndexOf('.');
  return dot > path.lastIndexOf('/') ? path.substring(dot + 1) : '';
}

bool isStaticCharacterOfflineImage(String path, Uint8List bytes) =>
    switch (characterOfflineImageExtension(path)) {
      'png' => _isPng(bytes),
      'jpg' || 'jpeg' => _isJpeg(bytes),
      'webp' => _isWebP(bytes),
      'gif' => _isGif(bytes),
      _ => false,
    };

bool _bounded(int width, int height) =>
    width > 0 &&
    height > 0 &&
    width <= BoundedRasterImage.maxDimension &&
    height <= BoundedRasterImage.maxDimension &&
    width * height <= BoundedRasterImage.maxPixels;

bool _isPng(Uint8List bytes) {
  try {
    BoundedRasterImage.validateStoredPng(bytes); // 拒绝 APNG 和超限尺寸。
    inspectCharacterPng(bytes, readMetadata: false); // 校验块 CRC 和 IDAT。
    return true;
  } on Exception {
    return false;
  }
}

bool _isJpeg(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) return false;
  final data = ByteData.sublistView(bytes);
  var offset = 2;
  var components = 0;
  var sawScan = false;
  var inScan = false;
  var scanHasData = false;
  while (offset < bytes.length) {
    if (bytes[offset++] != 0xff) {
      if (!inScan) return false;
      scanHasData = true;
      continue;
    }
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset == bytes.length) return false;
    final marker = bytes[offset++];
    if (inScan && marker == 0) {
      scanHasData = true; // 熵编码流中的转义 0xff。
      continue;
    }
    if (inScan && marker >= 0xd0 && marker <= 0xd7) continue;
    if (inScan && !scanHasData) return false;
    inScan = false;
    if (marker == 0xd9) return sawScan && offset == bytes.length;
    if (marker < 0xc0 ||
        (marker >= 0xd0 && marker <= 0xd8) ||
        marker == 0xdc || // DNL 能重新声明高度，不接受。
        marker == 0xde || // DHP 是分层 JPEG 的帧首标记。
        offset + 2 > bytes.length) {
      return false;
    }
    final length = data.getUint16(offset);
    if (length < 2 || length > bytes.length - offset) return false;
    if (marker <= 0xcf && marker != 0xc4 && marker != 0xcc) {
      // 仅接受单幅常见的 8-bit 顺序或渐进 JPEG。
      if ((marker != 0xc0 && marker != 0xc1 && marker != 0xc2) ||
          components != 0 ||
          length < 8 ||
          bytes[offset + 2] != 8 ||
          !_bounded(data.getUint16(offset + 5), data.getUint16(offset + 3))) {
        return false;
      }
      components = bytes[offset + 7];
      if (components < 1 || components > 4 || length != 8 + 3 * components) {
        return false;
      }
    } else if (marker == 0xda) {
      if (components == 0 || length < 8) return false;
      final scanComponents = bytes[offset + 2];
      if (scanComponents < 1 ||
          scanComponents > components ||
          length != 6 + 2 * scanComponents) {
        return false;
      }
      sawScan = inScan = true;
      scanHasData = false;
    }
    offset += length;
  }
  return false;
}

bool _isWebP(Uint8List bytes) {
  if (bytes.length < 20) return false;
  final data = ByteData.sublistView(bytes);
  // RIFF <size> WEBP。
  if (data.getUint32(0) != 0x52494646 ||
      data.getUint32(4, Endian.little) != bytes.length - 8 ||
      data.getUint32(8) != 0x57454250) {
    return false;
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
    if (next > bytes.length || (next != end && bytes[end] != 0)) return false;
    switch (kind) {
      case 0x56503858: // VP8X
        if (offset != 12 || length != 10 || (data.getUint32(start) & 0xc3ffffff) != 0) {
          return false; // 拒绝动画标志及保留位。
        }
        canvas = (1 + _u24(bytes, start + 4), 1 + _u24(bytes, start + 7));
        if (!_bounded(canvas.$1, canvas.$2)) return false;
        break;
      case 0x56503820: // VP8
        if (image != null ||
            length <= 10 ||
            (_u24(bytes, start) & 1) != 0 ||
            _u24(bytes, start + 3) != 0x2a019d) {
          return false;
        }
        image = (
          data.getUint16(start + 6, Endian.little),
          data.getUint16(start + 8, Endian.little),
        );
        break;
      case 0x5650384c: // VP8L
        if (image != null || sawAlpha || length <= 5 || bytes[start] != 0x2f) {
          return false;
        }
        final bits = data.getUint32(start + 1, Endian.little);
        if (bits >>> 29 != 0) return false;
        image = (1 + (bits & 0x3fff), 1 + ((bits >>> 14) & 0x3fff));
        break;
      case 0x414c5048: // ALPH
        if (canvas == null || image != null || sawAlpha || length <= 1) {
          return false;
        }
        sawAlpha = true;
        break;
      case 0x49434350: // ICCP
      case 0x45584946: // EXIF
      case 0x584d5020: // XMP
        if (canvas == null) return false;
        break;
      default:
        return false; // 包括 ANIM、ANMF。
    }
    offset = next;
  }
  return offset == bytes.length &&
      image != null &&
      _bounded(image.$1, image.$2) &&
      (canvas == null || canvas == image);
}

int _u24(Uint8List bytes, int at) =>
    bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16);

bool _isGif(Uint8List bytes) {
  if (bytes.length < 14) return false;
  final signature = String.fromCharCodes(bytes, 0, 6);
  if (signature != 'GIF87a' && signature != 'GIF89a') return false;
  final data = ByteData.sublistView(bytes);
  int u16(int at) => data.getUint16(at, Endian.little);
  final width = u16(6);
  final height = u16(8);
  if (!_bounded(width, height)) return false;

  int colorTableBytes(int flags) =>
      (flags & 0x80) == 0 ? 0 : 3 << ((flags & 7) + 1);
  final globalTable = colorTableBytes(bytes[10]);
  var offset = 13 + globalTable;
  var sawImage = false;
  bool skipBlocks({bool requireData = false}) {
    var hasData = false;
    while (offset < bytes.length) {
      final size = bytes[offset++];
      if (size == 0) return !requireData || hasData;
      if (size > bytes.length - offset) return false;
      hasData = true;
      offset += size;
    }
    return false;
  }

  while (offset < bytes.length) {
    final kind = bytes[offset++];
    if (kind == 0x3b) return sawImage && offset == bytes.length;
    if (kind == 0x21) {
      if (offset == bytes.length) return false;
      final label = bytes[offset++];
      if (label == 0xf9) {
        if (offset + 6 > bytes.length ||
            bytes[offset] != 4 ||
            bytes[offset + 5] != 0) {
          return false;
        }
        offset += 6;
      } else {
        if (label == 0xff) {
          if (offset + 12 > bytes.length || bytes[offset] != 11) return false;
          offset += 12;
        } else if (label != 0xfe) {
          return false;
        }
        if (!skipBlocks()) return false;
      }
      continue;
    }
    if (kind != 0x2c || sawImage || offset + 9 > bytes.length) return false;
    final frameWidth = u16(offset + 4);
    final frameHeight = u16(offset + 6);
    if (frameWidth == 0 ||
        frameHeight == 0 ||
        u16(offset) + frameWidth > width ||
        u16(offset + 2) + frameHeight > height) {
      return false;
    }
    final localTable = colorTableBytes(bytes[offset + 8]);
    if (globalTable == 0 && localTable == 0) return false;
    offset += 9 + localTable;
    if (offset >= bytes.length) return false;
    final codeSize = bytes[offset++];
    if (codeSize < 2 || codeSize > 8 || !skipBlocks(requireData: true)) {
      return false;
    }
    sawImage = true;
  }
  return false;
}
