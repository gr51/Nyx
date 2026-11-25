// 先检查 ZIP 原始目录与路径，再用 archive 文档 API 有界解压并核对校验和。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../../domain/models/plugin_manifest.dart';
import '../../domain/models/plugin_package.dart';
import 'plugin_manifest_codec.dart';

final class PluginPackageLimits {
  const PluginPackageLimits({
    this.archiveBytes = 16 * 1024 * 1024,
    this.totalBytes = 16 * 1024 * 1024,
    this.fileBytes = 4 * 1024 * 1024,
    this.jsBytes = 2 * 1024 * 1024,
    this.cssBytes = 512 * 1024,
    this.fileCount = 256,
  });
  final int archiveBytes;
  final int totalBytes;
  final int fileBytes;
  final int jsBytes;
  final int cssBytes;
  final int fileCount;
}

final class ValidatedPluginPackage {
  ValidatedPluginPackage._(
    this.manifest,
    this.digest,
    Map<String, Uint8List> files,
  ) : files = Map.unmodifiable(
        files.map((key, value) => MapEntry(key, value.asUnmodifiableView())),
      );
  final PluginManifest manifest;
  final String digest;
  final Map<String, Uint8List> files;
  int get uncompressedBytes =>
      files.values.fold(0, (sum, item) => sum + item.length);
}

final class PluginArchiveValidator {
  const PluginArchiveValidator({this.limits = const PluginPackageLimits()});
  final PluginPackageLimits limits;

  ValidatedPluginPackage validate(List<int> input) {
    try {
      if (input.length > limits.archiveBytes || input.length < 22) {
        _fail('size', '插件包大小无效');
      }
      final bytes = Uint8List.fromList(input);
      final entries = _ZipIndex(bytes, limits).read();
      final files = <String, Uint8List>{};
      for (final entry in entries) {
        if (entry.directory) continue;
        final output = _BoundedOutput(entry.size);
        final payload = Uint8List.sublistView(
          bytes,
          entry.dataOffset,
          entry.dataOffset + entry.compressed,
        );
        if (entry.method == 0) {
          output.writeBytes(payload);
        } else {
          // 不调用 ZipDecoder.verify/content，避免校验前无界解压与重复条目折叠。
          Inflate.stream(InputStream(payload), output);
        }
        final content = Uint8List.fromList(output.getBytes());
        if (content.length != entry.size || getCrc32(content) != entry.crc) {
          _fail('integrity', '插件包大小或校验和不匹配');
        }
        files[entry.name] = content;
      }
      final manifestBytes = files['manifest.json'];
      if (manifestBytes == null) _fail('manifest', '插件包缺少根目录 manifest.json');
      final manifest = PluginManifestCodec.decode(manifestBytes);
      if (!files.containsKey(manifest.entry)) _fail('entry', '插件入口文件不存在');
      final declared = {
        'manifest.json',
        manifest.entry,
        ...manifest.css,
        ...manifest.assets,
      };
      for (final path in [...manifest.css, ...manifest.assets]) {
        if (!files.containsKey(path)) _fail('entry', '插件清单引用的文件不存在');
      }
      for (final path in files.keys) {
        if (declared.contains(path)) continue;
        if (!path.startsWith('assets/') &&
            (path.endsWith('.js') || path.endsWith('.mjs'))) {
          continue;
        }
        _fail('contents', '插件包包含未声明或非插件文件');
      }
      return ValidatedPluginPackage._(
        manifest,
        sha256.convert(bytes).toString(),
        files,
      );
    } on PluginPackageException {
      rethrow;
    } catch (_) {
      _fail('archive', '插件包不是受支持的完整 ZIP');
    }
  }
}

final class _Entry {
  const _Entry(
    this.name,
    this.directory,
    this.size,
    this.compressed,
    this.method,
    this.crc,
    this.dataOffset,
  );
  final String name;
  final bool directory;
  final int size;
  final int compressed;
  final int method;
  final int crc;
  final int dataOffset;
}

final class _ZipIndex {
  _ZipIndex(this.bytes, this.limits) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  final PluginPackageLimits limits;
  int _u16(int offset) => data.getUint16(offset, Endian.little);
  int _u32(int offset) => data.getUint32(offset, Endian.little);
  void _range(int offset, int length) {
    if (offset < 0 || length < 0 || offset + length > bytes.length) {
      _fail('archive', 'ZIP 条目被截断');
    }
  }

  String _name(int offset, int length) {
    _range(offset, length);
    return utf8.decode(Uint8List.sublistView(bytes, offset, offset + length));
  }

  void _extra(int offset, int length) {
    final end = offset + length;
    _range(offset, length);
    while (offset < end) {
      if (offset + 4 > end) _fail('archive', 'ZIP 扩展字段无效');
      final kind = _u16(offset);
      final size = _u16(offset + 2);
      if (kind == 1) _fail('archive', '不支持 ZIP64 插件包');
      offset += 4 + size;
      if (offset > end) _fail('archive', 'ZIP 扩展字段无效');
    }
  }

  List<_Entry> read() {
    var end = -1;
    for (
      var offset = bytes.length - 22;
      offset >= max(0, bytes.length - 65557);
      offset--
    ) {
      if (_u32(offset) == 0x06054b50 &&
          offset + 22 + _u16(offset + 20) == bytes.length) {
        end = offset;
        break;
      }
    }
    if (end < 0 ||
        _u16(end + 4) != 0 ||
        _u16(end + 6) != 0 ||
        _u16(end + 8) != _u16(end + 10)) {
      _fail('archive', '不支持多卷或损坏的 ZIP');
    }
    final count = _u16(end + 10);
    final centralSize = _u32(end + 12);
    final central = _u32(end + 16);
    if (count == 0 ||
        count > limits.fileCount ||
        count == 65535 ||
        central + centralSize != end) {
      _fail('size', '插件包文件数或目录大小超限');
    }
    var cursor = central;
    var localCursor = 0;
    var total = 0;
    var js = 0;
    var css = 0;
    final paths = <String, bool>{};
    final result = <_Entry>[];
    for (var i = 0; i < count; i++) {
      _range(cursor, 46);
      if (_u32(cursor) != 0x02014b50) _fail('archive', 'ZIP 中央目录无效');
      final flags = _u16(cursor + 8);
      final method = _u16(cursor + 10);
      final crc = _u32(cursor + 16);
      final compressed = _u32(cursor + 20);
      final size = _u32(cursor + 24);
      final nameLength = _u16(cursor + 28);
      final extraLength = _u16(cursor + 30);
      final commentLength = _u16(cursor + 32);
      final attributes = _u32(cursor + 38);
      final local = _u32(cursor + 42);
      if ((flags & ~0x080e) != 0 ||
          (method != 0 && method != 8) ||
          _u16(cursor + 34) != 0 ||
          compressed == 0xffffffff ||
          size == 0xffffffff) {
        _fail('archive', '不支持加密、特殊压缩或 ZIP64 插件包');
      }
      final rawName = _name(cursor + 46, nameLength);
      final directory = rawName.endsWith('/');
      final name = directory
          ? rawName.substring(0, rawName.length - 1)
          : rawName;
      PluginManifestCodec.checkPath(name);
      final type = (attributes >> 16) & 0xf000;
      if ((type != 0 && type != (directory ? 0x4000 : 0x8000)) ||
          ((attributes & 0x10) != 0 && !directory)) {
        _fail('link', '插件包不允许链接或特殊文件');
      }
      final key = name.toLowerCase();
      if (paths.containsKey(key)) _fail('duplicate', '插件包存在重复条目');
      paths[key] = directory;
      if (directory && (size != 0 || compressed != 0)) {
        _fail('archive', '目录不能包含文件内容');
      }
      total += size;
      if (key.endsWith('.js') || key.endsWith('.mjs')) js += size;
      if (key.endsWith('.css')) css += size;
      if (total > limits.totalBytes ||
          size > limits.fileBytes ||
          js > limits.jsBytes ||
          css > limits.cssBytes ||
          (name == 'manifest.json' && size > 64 * 1024)) {
        _fail('size', '插件解压后大小超限');
      }
      _extra(cursor + 46 + nameLength, extraLength);
      cursor += 46 + nameLength + extraLength + commentLength;
      if (cursor > end || local != localCursor) {
        _fail('archive', 'ZIP 条目重叠或目录顺序无效');
      }
      _range(local, 30);
      if (_u32(local) != 0x04034b50 ||
          _u16(local + 6) != flags ||
          _u16(local + 8) != method) {
        _fail('archive', 'ZIP 本地条目不匹配');
      }
      final localNameLength = _u16(local + 26);
      final localExtraLength = _u16(local + 28);
      if (_name(local + 30, localNameLength) != rawName) {
        _fail('archive', 'ZIP 条目路径不一致');
      }
      _extra(local + 30 + localNameLength, localExtraLength);
      final payload = local + 30 + localNameLength + localExtraLength;
      _range(payload, compressed);
      localCursor = payload + compressed;
      if ((flags & 8) == 0) {
        if (_u32(local + 14) != crc ||
            _u32(local + 18) != compressed ||
            _u32(local + 22) != size) {
          _fail('archive', 'ZIP 条目大小不一致');
        }
      } else {
        if ((_u32(local + 14) != 0 && _u32(local + 14) != crc) ||
            (_u32(local + 18) != 0 && _u32(local + 18) != compressed) ||
            (_u32(local + 22) != 0 && _u32(local + 22) != size)) {
          _fail('archive', 'ZIP 条目大小不一致');
        }
        _range(localCursor, 12);
        if (_u32(localCursor) == 0x08074b50) localCursor += 4;
        _range(localCursor, 12);
        if (_u32(localCursor) != crc ||
            _u32(localCursor + 4) != compressed ||
            _u32(localCursor + 8) != size) {
          _fail('archive', 'ZIP 数据描述符不一致');
        }
        localCursor += 12;
      }
      if (localCursor > central) _fail('archive', 'ZIP 内容越过中央目录');
      result.add(
        _Entry(name, directory, size, compressed, method, crc, payload),
      );
    }
    if (cursor != end || localCursor != central) {
      _fail('archive', 'ZIP 包含隐藏或缺失条目');
    }
    for (final path in paths.keys) {
      var slash = path.indexOf('/');
      while (slash >= 0) {
        if (paths[path.substring(0, slash)] == false) {
          _fail('duplicate', '插件文件和目录路径冲突');
        }
        slash = path.indexOf('/', slash + 1);
      }
    }
    return result;
  }
}

final class _BoundedOutput extends OutputStream {
  _BoundedOutput(this.limit) : super(size: min(limit + 1, 4096));
  final int limit;
  void _check(int count) {
    if (count < 0 || count > limit - length) _fail('size', '插件实际解压大小超限');
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, [int? len]) {
    _check(len ?? bytes.length);
    super.writeBytes(bytes, len);
  }

  @override
  void writeInputStream(InputStreamBase stream) {
    _check(stream.length);
    super.writeInputStream(stream);
  }
}

Never _fail(String code, String message) =>
    throw PluginPackageException(code, message);
