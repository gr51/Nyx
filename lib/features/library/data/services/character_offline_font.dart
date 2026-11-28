// 校验卡包的本地 WOFF/WOFF2 外壳和解压预算，字体表由 WebView 自带校验器读取。
import 'dart:typed_data';

const characterOfflineFontExtensions = {'woff', 'woff2'};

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
      size > 8 * 1024 * 1024) {
    return false;
  }
  if (!isWoff2) return _validWoff(bytes, data, tables, size);
  return _validWoff2(bytes, data, size);
}

bool _validWoff(Uint8List bytes, ByteData data, int tables, int sfntSize) {
  final directoryEnd = 44 + 20 * tables;
  if (directoryEnd > bytes.length) return false;
  final ranges = <(int, int)>[];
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
    ranges.add((tableOffset, tableOffset + compressedLength));
  }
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
      ((metadataLength == 0) != (originalMetadataLength == 0))) {
    return false;
  }
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  for (var index = 1; index < ranges.length; index++) {
    if (ranges[index].$1 < ranges[index - 1].$2) return false;
  }
  return sfntSize >= 12 + 16 * tables;
}

bool _validWoff2(Uint8List bytes, ByteData data, int sfntSize) {
  final compressedSize = data.getUint32(20);
  final metadataOffset = data.getUint32(28);
  final metadataLength = data.getUint32(32);
  final originalMetadataLength = data.getUint32(36);
  final privateOffset = data.getUint32(40);
  final privateLength = data.getUint32(44);
  if (compressedSize == 0 || compressedSize > bytes.length - 48) return false;
  final ranges = <(int, int)>[(48, 48 + compressedSize)];
  if (!_addOptionalRange(
        ranges,
        metadataOffset,
        metadataLength,
        bytes.length,
      ) ||
      !_addOptionalRange(ranges, privateOffset, privateLength, bytes.length)) {
    return false;
  }
  if ((metadataLength == 0) != (originalMetadataLength == 0)) return false;
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  for (var index = 1; index < ranges.length; index++) {
    if (ranges[index].$1 < ranges[index - 1].$2) return false;
  }
  return sfntSize >= 12;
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
