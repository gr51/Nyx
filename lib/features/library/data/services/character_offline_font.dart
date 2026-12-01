// 校验卡包 WOFF/WOFF2 目录、原始长度和声明的解压预算，压缩内容交给 WebView 校验。
import 'dart:typed_data';

const characterOfflineFontExtensions = {'woff', 'woff2'};
const _maxDecodedFontBytes = 8 * 1024 * 1024;
const _glyfTag = 0x676c7966;
const _locaTag = 0x6c6f6361;
const _hmtxTag = 0x686d7478;

bool isCharacterOfflineFont(String extension, Uint8List bytes) {
  final isWoff2 = extension == 'woff2';
  final header = isWoff2 ? 48 : 44;
  if (!characterOfflineFontExtensions.contains(extension) ||
      bytes.length <= header) {
    return false;
  }
  final data = ByteData.sublistView(bytes);
  final signature = isWoff2 ? 0x774f4632 : 0x774f4646; // wOF2 / wOFF
  final flavor = data.getUint32(4);
  final tables = data.getUint16(12);
  final size = data.getUint32(16);
  if (data.getUint32(0) != signature ||
      (flavor != 0x00010000 && flavor != 0x4f54544f) ||
      data.getUint32(8) != bytes.length ||
      tables == 0 ||
      tables > 256 ||
      data.getUint16(14) != 0 ||
      size < 12 + 16 * tables ||
      size > _maxDecodedFontBytes) {
    return false;
  }
  if (!isWoff2) return _validWoff(bytes, data, tables, size);
  return _validWoff2(bytes, data, tables);
}

bool _validWoff(Uint8List bytes, ByteData data, int tables, int sfntSize) {
  final directoryEnd = 44 + 20 * tables;
  if (directoryEnd > bytes.length) return false;
  final ranges = <(int, int)>[];
  var decodedSize = 12 + 16 * tables;
  for (var index = 0; index < tables; index++) {
    final offset = 44 + index * 20;
    final tableOffset = data.getUint32(offset + 4);
    final compressedLength = data.getUint32(offset + 8);
    final originalLength = data.getUint32(offset + 12);
    if (compressedLength == 0 ||
        compressedLength > originalLength ||
        tableOffset < directoryEnd ||
        tableOffset > bytes.length ||
        compressedLength > bytes.length - tableOffset) {
      return false;
    }
    decodedSize += (originalLength + 3) & ~3;
    if (decodedSize > _maxDecodedFontBytes) return false;
    ranges.add((tableOffset, tableOffset + compressedLength));
  }
  // 声明的 sfnt 长度不得超过目录中各表还原后的总长度。
  if (sfntSize > decodedSize) return false;
  final metadataOffset = data.getUint32(24);
  final metadataLength = data.getUint32(28);
  final originalMetadataLength = data.getUint32(32);
  final privateOffset = data.getUint32(36);
  final privateLength = data.getUint32(40);
  if (!_addOptionalRange(
        ranges,
        metadataOffset,
        metadataLength,
        bytes.length,
        minimumOffset: directoryEnd,
      ) ||
      !_addOptionalRange(
        ranges,
        privateOffset,
        privateLength,
        bytes.length,
        minimumOffset: directoryEnd,
      ) ||
      ((metadataLength == 0) != (originalMetadataLength == 0)) ||
      originalMetadataLength > _maxDecodedFontBytes - decodedSize) {
    return false;
  }
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  for (var index = 1; index < ranges.length; index++) {
    if (ranges[index].$1 < ranges[index - 1].$2) return false;
  }
  return true;
}

bool _validWoff2(Uint8List bytes, ByteData data, int tables) {
  var cursor = 48;
  var decodedSize = 12 + 16 * tables;
  var streamSize = 0;
  bool? glyfTransformed;
  bool? locaTransformed;
  for (var index = 0; index < tables; index++) {
    if (cursor >= bytes.length) return false;
    final flags = bytes[cursor++];
    final tagIndex = flags & 0x3f;
    // 只需识别会改变目录长度编码规则的三种标签；其余表不展开内容。
    final int tag;
    if (tagIndex == 63) {
      if (bytes.length - cursor < 4) return false;
      tag = data.getUint32(cursor);
      cursor += 4;
    } else {
      tag = switch (tagIndex) {
        3 => _hmtxTag,
        10 => _glyfTag,
        11 => _locaTag,
        _ => -1,
      };
    }
    final version = flags >> 6;
    final isOutline = tag == _glyfTag || tag == _locaTag;
    final validVersion = isOutline
        ? version == 0 || version == 3
        : version == 0 || (tag == _hmtxTag && version == 1);
    if (!validVersion) return false;
    final transformed = isOutline ? version == 0 : version != 0;
    final original = _readBase128(bytes, cursor);
    if (original == null) return false;
    cursor = original.$2;
    decodedSize += (original.$1 + 3) & ~3;
    var storedLength = original.$1;
    if (transformed) {
      final length = _readBase128(bytes, cursor);
      if (length == null) return false;
      cursor = length.$2;
      storedLength = length.$1;
      if (tag == _locaTag && storedLength != 0) return false;
    }
    if (tag == _glyfTag) glyfTransformed = transformed;
    if (tag == _locaTag) locaTransformed = transformed;
    streamSize += storedLength;
    if (decodedSize > _maxDecodedFontBytes ||
        streamSize > _maxDecodedFontBytes) {
      return false;
    }
  }
  if ((glyfTransformed == true || locaTransformed == true) &&
      glyfTransformed != locaTransformed) {
    return false;
  }
  final compressedSize = data.getUint32(20);
  final metadataOffset = data.getUint32(28);
  final metadataLength = data.getUint32(32);
  final originalMetadataLength = data.getUint32(36);
  final privateOffset = data.getUint32(40);
  final privateLength = data.getUint32(44);
  if (compressedSize == 0 || compressedSize > bytes.length - cursor) {
    return false;
  }
  final ranges = <(int, int)>[(cursor, cursor + compressedSize)];
  if (!_addOptionalRange(
        ranges,
        metadataOffset,
        metadataLength,
        bytes.length,
        minimumOffset: cursor,
      ) ||
      !_addOptionalRange(
        ranges,
        privateOffset,
        privateLength,
        bytes.length,
        minimumOffset: cursor,
      ) ||
      ((metadataLength == 0) != (originalMetadataLength == 0)) ||
      originalMetadataLength > _maxDecodedFontBytes - decodedSize ||
      originalMetadataLength > _maxDecodedFontBytes - streamSize) {
    return false;
  }
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  for (var index = 1; index < ranges.length; index++) {
    if (ranges[index].$1 < ranges[index - 1].$2) return false;
  }
  // WOFF2 的 totalSfntSize 是提示值；变换后 glyf 的重建长度可能不同。
  return true;
}

(int, int)? _readBase128(Uint8List bytes, int offset) {
  var value = 0;
  for (var index = 0; index < 5; index++) {
    if (offset >= bytes.length) return null;
    final byte = bytes[offset++];
    if ((index == 0 && byte == 0x80) || value > 0x01ffffff) return null;
    value = (value << 7) | (byte & 0x7f);
    if ((byte & 0x80) == 0) return (value, offset);
  }
  return null;
}

bool _addOptionalRange(
  List<(int, int)> ranges,
  int offset,
  int length,
  int fileLength, {
  int minimumOffset = 48,
}) {
  if (length == 0) return offset == 0;
  if (offset < minimumOffset ||
      offset > fileLength ||
      length > fileLength - offset) {
    return false;
  }
  ranges.add((offset, offset + length));
  return true;
}
