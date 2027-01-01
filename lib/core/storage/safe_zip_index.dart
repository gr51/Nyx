// 为角色、插件和备份共用严格 ZIP 预检，校验路径、重复条目及实际解压完整性。
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';

enum UnsafeZipReason {
  path,
  link,
  duplicate,
  archive,
  integrity,
  size,
}

final class UnsafeZipException implements Exception {
  const UnsafeZipException(this.reason);

  final UnsafeZipReason reason;

  bool get limitExceeded => reason == UnsafeZipReason.size;
}

void checkSafeArchivePath(String path) {
  if (path.isEmpty ||
      path.contains('\\') ||
      path.contains(':') ||
      path.codeUnits.any((unit) => unit < 32 || unit == 127) ||
      path
          .split('/')
          .any(
            (part) =>
                part.isEmpty ||
                part == '.' ||
                part == '..' ||
                part.endsWith('.') ||
                part.endsWith(' '),
          )) {
    _throwUnsafe(UnsafeZipReason.path);
  }
}

final class SafeZipLimits {
  const SafeZipLimits({
    this.archiveBytes,
    this.totalBytes,
    this.fileBytes,
    this.entries,
    this.compressionRatio,
  });

  final int? archiveBytes;
  final int? totalBytes;
  final int? fileBytes;
  final int? entries;
  final int? compressionRatio;
}

final class SafeZipEntry {
  const SafeZipEntry({
    required this.name,
    required this.offset,
    required this.compressed,
    required this.size,
    required this.method,
    required this.crc,
    required this.directory,
  });

  final String name;
  final int offset;
  final int compressed;
  final int size;
  final int method;
  final int crc;
  final bool directory;
}

abstract interface class ZipByteSource {
  int get length;

  Uint8List read(int offset, int length);
}

final class MemoryZipSource implements ZipByteSource {
  const MemoryZipSource(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int offset, int length) =>
      Uint8List.sublistView(bytes, offset, offset + length);
}

final class FileZipSource implements ZipByteSource {
  FileZipSource(File file)
    : _handle = file.openSync(),
      length = file.lengthSync();

  final RandomAccessFile _handle;

  @override
  final int length;

  int _cachedAt = -1;
  Uint8List _cache = Uint8List(0);

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > length) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    if (offset < _cachedAt || offset + count > _cachedAt + _cache.length) {
      _cachedAt = offset;
      _handle.setPositionSync(offset);
      _cache = _handle.readSync(min(length - offset, max(65536, count)));
    }
    if (offset + count > _cachedAt + _cache.length) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    return Uint8List.sublistView(
      _cache,
      offset - _cachedAt,
      offset - _cachedAt + count,
    );
  }

  void close() => _handle.closeSync();
}

final class SafeZipIndex {
  SafeZipIndex(
    this.source, {
    required this.limits,
    this.checkPath,
    this.checkEntry,
    this.invalidDirectoryReason = UnsafeZipReason.archive,
  }) {
    entries = Map.unmodifiable(_index());
  }

  final ZipByteSource source;
  final SafeZipLimits limits;
  final void Function(String)? checkPath;
  final void Function(SafeZipEntry)? checkEntry;
  // Existing importers can retain their public failure classification while
  // sharing exactly the same structural ZIP checks.
  final UnsafeZipReason invalidDirectoryReason;
  late final Map<String, SafeZipEntry> entries;

  int _u16(int offset) {
    _range(offset, 2);
    return ByteData.sublistView(
      source.read(offset, 2),
    ).getUint16(0, Endian.little);
  }

  int _u32(int offset) {
    _range(offset, 4);
    return ByteData.sublistView(
      source.read(offset, 4),
    ).getUint32(0, Endian.little);
  }

  void _range(int offset, int length) {
    if (offset < 0 || length < 0 || offset + length > source.length) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
  }

  String _name(int offset, int length) {
    _range(offset, length);
    try {
      return utf8.decode(source.read(offset, length));
    } on FormatException {
      _throwUnsafe(UnsafeZipReason.path);
    }
  }

  void _extra(int offset, int length) {
    _range(offset, length);
    final end = offset + length;
    while (offset < end) {
      if (offset + 4 > end) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      final kind = _u16(offset);
      final fieldLength = _u16(offset + 2);
      if (kind == 1) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      offset += 4 + fieldLength;
      if (offset > end) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
    }
  }

  Map<String, SafeZipEntry> _index() {
    if (limits.archiveBytes != null && source.length > limits.archiveBytes!) {
      _limit();
    }
    if (source.length < 22) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    var end = -1;
    for (
      var at = source.length - 22;
      at >= max(0, source.length - 65557);
      at--
    ) {
      if (_u32(at) == 0x06054b50 &&
          at + 22 + _u16(at + 20) == source.length) {
        end = at;
        break;
      }
    }
    if (end < 0 ||
        _u16(end + 4) != 0 ||
        _u16(end + 6) != 0 ||
        _u16(end + 8) != _u16(end + 10)) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    final count = _u16(end + 10);
    final centralSize = _u32(end + 12);
    final central = _u32(end + 16);
    if (limits.entries != null && count > limits.entries!) {
      _limit();
    }
    if (count == 65535) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    if (count == 0 || central + centralSize != end) {
      _throwUnsafe(invalidDirectoryReason);
    }
    if (central == 0xffffffff || centralSize == 0xffffffff) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    var cursor = central;
    var localCursor = 0;
    var total = 0;
    final paths = <String, bool>{};
    final result = <String, SafeZipEntry>{};
    for (var index = 0; index < count; index++) {
      _range(cursor, 46);
      if (_u32(cursor) != 0x02014b50) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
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
        _throwUnsafe(UnsafeZipReason.archive);
      }
      final rawName = _name(cursor + 46, nameLength);
      final directory = rawName.endsWith('/');
      final name = directory
          ? rawName.substring(0, rawName.length - 1)
          : rawName;
      checkSafeArchivePath(name);
      checkPath?.call(name);
      final type = (attributes >> 16) & 0xf000;
      if ((type != 0 && type != (directory ? 0x4000 : 0x8000)) ||
          ((attributes & 0x10) != 0 && !directory)) {
        _throwUnsafe(UnsafeZipReason.link);
      }
      final key = name.toLowerCase();
      if (paths.containsKey(key)) {
        _throwUnsafe(UnsafeZipReason.duplicate);
      }
      paths[key] = directory;
      if (directory && (size != 0 || compressed != 0)) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      if ((limits.archiveBytes != null && compressed > limits.archiveBytes!) ||
          (limits.fileBytes != null && size > limits.fileBytes!) ||
          (limits.compressionRatio != null &&
              size > max(1, compressed) * limits.compressionRatio!)) {
        _limit();
      }
      if (method == 0 && compressed != size) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      total += size;
      if (limits.totalBytes != null && total > limits.totalBytes!) {
        _limit();
      }
      _extra(cursor + 46 + nameLength, extraLength);
      cursor += 46 + nameLength + extraLength + commentLength;
      if (cursor > end || local != localCursor) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      _range(local, 30);
      if (_u32(local) != 0x04034b50 ||
          _u16(local + 6) != flags ||
          _u16(local + 8) != method) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      final localNameLength = _u16(local + 26);
      final localExtraLength = _u16(local + 28);
      if (_name(local + 30, localNameLength) != rawName) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      _extra(local + 30 + localNameLength, localExtraLength);
      final payload = local + 30 + localNameLength + localExtraLength;
      _range(payload, compressed);
      localCursor = payload + compressed;
      if ((flags & 8) == 0) {
        if (_u32(local + 14) != crc ||
            _u32(local + 18) != compressed ||
            _u32(local + 22) != size) {
          _throwUnsafe(UnsafeZipReason.archive);
        }
      } else {
        if ((_u32(local + 14) != 0 && _u32(local + 14) != crc) ||
            (_u32(local + 18) != 0 && _u32(local + 18) != compressed) ||
            (_u32(local + 22) != 0 && _u32(local + 22) != size)) {
          _throwUnsafe(UnsafeZipReason.archive);
        }
        _range(localCursor, 12);
        if (_u32(localCursor) == 0x08074b50) {
          _range(localCursor + 4, 12);
          final signedDescriptor =
              _u32(localCursor + 4) == crc &&
              _u32(localCursor + 8) == compressed &&
              _u32(localCursor + 12) == size;
          if (signedDescriptor) {
            localCursor += 4;
          }
        }
        _range(localCursor, 12);
        if (_u32(localCursor) != crc ||
            _u32(localCursor + 4) != compressed ||
            _u32(localCursor + 8) != size) {
          _throwUnsafe(UnsafeZipReason.archive);
        }
        localCursor += 12;
      }
      if (localCursor > central) {
        _throwUnsafe(UnsafeZipReason.archive);
      }
      final entry = SafeZipEntry(
        name: name,
        offset: payload,
        compressed: compressed,
        size: size,
        method: method,
        crc: crc,
        directory: directory,
      );
      checkEntry?.call(entry);
      result[name] = entry;
    }
    if (cursor != end || localCursor != central) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    for (final path in paths.keys) {
      var separator = path.indexOf('/');
      while (separator >= 0) {
        if (paths[path.substring(0, separator)] == false) {
          _throwUnsafe(UnsafeZipReason.duplicate);
        }
        separator = path.indexOf('/', separator + 1);
      }
    }
    return result;
  }

  Uint8List? readFile(String path) {
    final entry = entries[path];
    if (entry == null || entry.directory) {
      return null;
    }
    final output = _BoundedZipOutput(entry.size);
    final payload = source.read(entry.offset, entry.compressed);
    try {
      if (entry.method == 0) {
        output.writeBytes(payload);
      } else {
        final input = InputStream(payload);
        Inflate.stream(input, output);
        if (!input.isEOS) {
          _throwUnsafe(UnsafeZipReason.integrity);
        }
      }
    } on UnsafeZipException {
      rethrow;
    } catch (_) {
      _throwUnsafe(UnsafeZipReason.integrity);
    }
    final result = Uint8List.fromList(output.getBytes());
    if (result.length != entry.size || getCrc32(result) != entry.crc) {
      _throwUnsafe(UnsafeZipReason.integrity);
    }
    return result;
  }
}

Never _limit() =>
    throw const UnsafeZipException(UnsafeZipReason.size);

Never _throwUnsafe(UnsafeZipReason reason) =>
    throw UnsafeZipException(reason);

final class _BoundedZipOutput extends OutputStream {
  _BoundedZipOutput(this.limit) : super(size: min(limit + 1, 4096));

  final int limit;

  void _check(int count) {
    if (count < 0 || count > limit - length) {
      _throwUnsafe(UnsafeZipReason.size);
    }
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

  @override
  List<int> subset(int start, [int? end]) {
    final from = start < 0 ? length + start : start;
    final to = end == null ? length : end < 0 ? length + end : end;
    if (start >= 0 || from < 0 || to < from || to > length) {
      _throwUnsafe(UnsafeZipReason.archive);
    }
    return super.subset(start, end);
  }
}
