// 覆盖共享 ZIP 索引的路径、链接、重复、解压限额、CRC 和带签名数据描述符。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/safe_zip_index.dart';

import '../../features/plugins/plugin_package_fixture.dart';

const _limits = SafeZipLimits(
  archiveBytes: 1024 * 1024, totalBytes: 1024 * 1024,
  fileBytes: 65536, entries: 16, compressionRatio: 200,
);

SafeZipIndex _index(Uint8List bytes) => SafeZipIndex(MemoryZipSource(bytes), limits: _limits);

void main() {
  test('stored and deflated files read with exact CRC', () {
    for (final method in [0, 8]) {
      final bytes = utf8.encode('synthetic content');
      final index = _index(testZip([ZipTestEntry('a.txt', bytes, method: method)]));
      expect(index.readFile('a.txt'), bytes);
      expect(index.readFile('missing'), isNull);
    }
  });

  test('unsafe paths, links and collisions are rejected before extraction', () {
    for (final path in ['/absolute', '../escape', r'a\b', 'a/../b', 'a//b', 'C:/x']) {
      expect(() => _index(testZip([ZipTestEntry(path, [1])])), throwsA(isA<UnsafeZipException>()));
    }
    for (final entries in [
      [ZipTestEntry('a', [1]), ZipTestEntry('A', [2])],
      [ZipTestEntry('a', [1]), ZipTestEntry('a/b', [2])],
      [ZipTestEntry('link', [1], mode: 0xa000)],
      [ZipTestEntry('a', [1], localName: 'b')],
    ]) {
      expect(() => _index(testZip(entries)), throwsA(isA<UnsafeZipException>()));
    }
  });

  test('CRC corruption and false uncompressed size are rejected', () {
    final bytes = testZip([ZipTestEntry('a', [1, 2, 3])]);
    bytes[31] ^= 1;
    expect(() => _index(bytes).readFile('a'), throwsA(isA<UnsafeZipException>()));
    expect(
      () => _index(testZip([ZipTestEntry('a', [1], declaredSize: 65537)])),
      throwsA(isA<UnsafeZipException>().having((e) => e.reason, 'reason', UnsafeZipReason.size)),
    );
  });

  test('signed data descriptor advances exactly sixteen bytes', () {
    final original = testZip([ZipTestEntry('a', [1, 2, 3])]);
    final data = ByteData.sublistView(original);
    final centralAt = data.getUint32(original.length - 6, Endian.little);
    final descriptor = ByteData(16)
      ..setUint32(0, 0x08074b50, Endian.little)
      ..setUint32(4, data.getUint32(14, Endian.little), Endian.little)
      ..setUint32(8, 3, Endian.little)
      ..setUint32(12, 3, Endian.little);
    final modified = (BytesBuilder()
      ..add(original.sublist(0, centralAt))
      ..add(descriptor.buffer.asUint8List())
      ..add(original.sublist(centralAt))).takeBytes();
    final patched = ByteData.sublistView(modified)
      ..setUint16(6, 0x0808, Endian.little)
      ..setUint32(14, 0, Endian.little)
      ..setUint32(18, 0, Endian.little)
      ..setUint32(22, 0, Endian.little)
      ..setUint16(centralAt + 16 + 8, 0x0808, Endian.little);
    patched.setUint32(modified.length - 6, centralAt + 16, Endian.little);
    expect(_index(modified).readFile('a'), [1, 2, 3]);
  });
}
