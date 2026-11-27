// 校验卡包的本地 WOFF/WOFF2 外壳和解压预算，字体表由 WebView 自带校验器读取。
import 'dart:typed_data';

const characterOfflineFontExtensions = {'woff', 'woff2'};

bool isCharacterOfflineFont(String extension, Uint8List bytes) {
  final isWoff2 = extension == 'woff2';
  final header = isWoff2 ? 48 : 44;
  if (!characterOfflineFontExtensions.contains(extension) || bytes.length <= header) {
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
      tables == 0 || tables > 256 || data.getUint16(14) != 0 ||
      size < 12 + 16 * tables || size > 8 * 1024 * 1024) {
    return false;
  }
  if (!isWoff2) return header + 20 * tables < bytes.length;
  final compressedSize = data.getUint32(20);
  return compressedSize > 0 && compressedSize < bytes.length - header;
}
