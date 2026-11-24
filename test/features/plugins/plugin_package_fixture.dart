// 构造完全本地的合成插件 ZIP 样本，覆盖恶意元数据而不包含第三方代码或素材。
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

Map<String, Object> pluginManifest({
  String id = 'sample_plugin',
  String version = '1.0.0',
  List<String> capabilities = const ['storage.local'],
  List<String> assets = const [],
  List<String> css = const [],
}) => {
  'schemaVersion': 1,
  'abiVersion': 1,
  'id': id,
  'name': '本地测试插件',
  'version': version,
  'entry': 'main.mjs',
  'capabilities': capabilities,
  'assets': assets,
  'css': css,
};

final class ZipTestEntry {
  ZipTestEntry(
    this.name,
    List<int> bytes, {
    this.mode = 0x8000,
    this.method = 0,
    this.flags = 0x0800,
    this.declaredSize,
    this.localName,
  }) : bytes = Uint8List.fromList(bytes);
  final String name;
  final Uint8List bytes;
  final int mode;
  final int method;
  final int flags;
  final int? declaredSize;
  final String? localName;
}

Uint8List pluginZip({
  Map<String, Object?>? manifest,
  List<ZipTestEntry> extra = const [],
  String source = 'throw new Error("installation must never execute");',
  bool includeEntry = true,
}) => testZip([
  ZipTestEntry(
    'manifest.json',
    utf8.encode(jsonEncode(manifest ?? pluginManifest())),
  ),
  if (includeEntry) ZipTestEntry('main.mjs', utf8.encode(source)),
  ...extra,
]);

Uint8List testZip(List<ZipTestEntry> entries) {
  final local = BytesBuilder();
  final central = BytesBuilder();
  for (final entry in entries) {
    final name = utf8.encode(entry.name);
    final localName = utf8.encode(entry.localName ?? entry.name);
    final payload = entry.method == 8
        ? Deflate(entry.bytes).getBytes()
        : entry.bytes;
    final crc = getCrc32(entry.bytes);
    final offset = local.length;
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, entry.flags, Endian.little)
      ..setUint16(8, entry.method, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, entry.declaredSize ?? entry.bytes.length, Endian.little)
      ..setUint16(26, localName.length, Endian.little);
    local.add(header.buffer.asUint8List());
    local.add(localName);
    local.add(payload);
    final index = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 0x0314, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, entry.flags, Endian.little)
      ..setUint16(10, entry.method, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, entry.declaredSize ?? entry.bytes.length, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(38, entry.mode << 16, Endian.little)
      ..setUint32(42, offset, Endian.little);
    central.add(index.buffer.asUint8List());
    central.add(name);
  }
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, central.length, Endian.little)
    ..setUint32(16, local.length, Endian.little);
  return (BytesBuilder()
        ..add(local.takeBytes())
        ..add(central.takeBytes())
        ..add(end.buffer.asUint8List()))
      .takeBytes();
}
