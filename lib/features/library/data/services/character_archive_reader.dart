// 完整预检 ZIP 的路径、条目及大小，提供只读目录嗅探并按需有界解压角色内容。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';

typedef _Entry = ({int offset, int compressed, int size, int method, int crc, bool directory});

void checkCharacterArchivePath(String path) {
  if (path.isEmpty || path.contains('\\') || path.contains(':') ||
      path.codeUnits.any((unit) => unit < 32 || unit == 127) ||
      path.split('/').any((part) => part.isEmpty || part == '.' || part == '..' ||
          part.endsWith('.') || part.endsWith(' '))) {
    _invalid();
  }
}

final class CharacterArchiveReader {
  CharacterArchiveReader(this._bytes) { _entries = _index(); }
  final Uint8List _bytes;
  late final Map<String, _Entry> _entries;
  /// 只检查预检后的中央目录，不解压条目内容。
  bool containsFile(String path) => _entries[path]?.directory == false;

  List<String> get filePaths => List.unmodifiable([
    for (final entry in _entries.entries)
      if (!entry.value.directory) entry.key,
  ]);
  int get uncompressedBytes =>
      _entries.values.fold(0, (total, entry) => total + entry.size);
  int get largestFileBytes =>
      _entries.values.fold(0, (largest, entry) => max(largest, entry.size));

  late final _data = ByteData.sublistView(_bytes);
  int _u16(int offset) => _data.getUint16(offset, Endian.little);
  int _u32(int offset) => _data.getUint32(offset, Endian.little);
  void _range(int offset, int length) {
    if (offset < 0 || length < 0 || offset + length > _bytes.length) _invalid();
  }
  String _name(int offset, int length) {
    _range(offset, length);
    return utf8.decode(Uint8List.sublistView(_bytes, offset, offset + length));
  }
  void _extra(int offset, int length) {
    _range(offset, length);
    final end = offset + length;
    while (offset < end) {
      if (offset + 4 > end || _u16(offset) == 1) _invalid();
      offset += 4 + _u16(offset + 2);
      if (offset > end) _invalid();
    }
  }

  Map<String, _Entry> _index() {
    if (_bytes.length > maxCardFileBytes) _tooLarge();
    if (_bytes.length < 22) _invalid();
    var end = -1;
    for (var at = _bytes.length - 22; at >= max(0, _bytes.length - 65557); at--) {
      if (_u32(at) == 0x06054b50 && at + 22 + _u16(at + 20) == _bytes.length) {
        end = at; break;
      }
    }
    if (end < 0 || _u16(end + 4) != 0 || _u16(end + 6) != 0 ||
        _u16(end + 8) != _u16(end + 10)) {
      _invalid();
    }
    final count = _u16(end + 10);
    final central = _u32(end + 16);
    if (count > 256) _tooLarge();
    if (count == 0 || central + _u32(end + 12) != end) _invalid();
    var cursor = central;
    var localCursor = 0;
    var total = 0;
    final paths = <String, bool>{};
    final entries = <String, _Entry>{};
    for (var i = 0; i < count; i++) {
      _range(cursor, 46);
      if (_u32(cursor) != 0x02014b50) _invalid();
      final flags = _u16(cursor + 8), method = _u16(cursor + 10);
      final crc = _u32(cursor + 16), compressed = _u32(cursor + 20), size = _u32(cursor + 24);
      final nameLength = _u16(cursor + 28), extraLength = _u16(cursor + 30);
      final commentLength = _u16(cursor + 32), attributes = _u32(cursor + 38), local = _u32(cursor + 42);
      if ((flags & ~0x080e) != 0 || (method != 0 && method != 8) ||
          _u16(cursor + 34) != 0 || compressed == 0xffffffff || size == 0xffffffff) {
        _invalid();
      }
      final rawName = _name(cursor + 46, nameLength);
      final directory = rawName.endsWith('/');
      final name = directory ? rawName.substring(0, rawName.length - 1) : rawName;
      checkCharacterArchivePath(name);
      final type = (attributes >> 16) & 0xf000;
      if ((type != 0 && type != (directory ? 0x4000 : 0x8000)) ||
          ((attributes & 0x10) != 0 && !directory)) {
        _invalid();
      }
      final key = name.toLowerCase();
      if (paths.containsKey(key)) _invalid();
      paths[key] = directory;
      if (directory && (size != 0 || compressed != 0)) _invalid();
      if (compressed > maxCardFileBytes || size > maxCardFileBytes ||
          (key == 'card.json' && size > maxCardDocumentBytes)) {
        _tooLarge();
      }
      if (method == 0 && compressed != size) _invalid();
      total += size;
      if (total > 32 * 1024 * 1024) _tooLarge();
      _extra(cursor + 46 + nameLength, extraLength);
      cursor += 46 + nameLength + extraLength + commentLength;
      if (cursor > end || local != localCursor) _invalid();
      _range(local, 30);
      if (_u32(local) != 0x04034b50 || _u16(local + 6) != flags || _u16(local + 8) != method) _invalid();
      final localNameLength = _u16(local + 26), localExtraLength = _u16(local + 28);
      if (_name(local + 30, localNameLength) != rawName) _invalid();
      _extra(local + 30 + localNameLength, localExtraLength);
      final payload = local + 30 + localNameLength + localExtraLength;
      _range(payload, compressed);
      localCursor = payload + compressed;
      if ((flags & 8) == 0) {
        if (_u32(local + 14) != crc || _u32(local + 18) != compressed || _u32(local + 22) != size) _invalid();
      } else {
        if ((_u32(local + 14) != 0 && _u32(local + 14) != crc) ||
            (_u32(local + 18) != 0 && _u32(local + 18) != compressed) ||
            (_u32(local + 22) != 0 && _u32(local + 22) != size)) {
          _invalid();
        }
        _range(localCursor, 12);
        if (_u32(localCursor) == 0x08074b50) localCursor += 4;
        _range(localCursor, 12);
        if (_u32(localCursor) != crc || _u32(localCursor + 4) != compressed || _u32(localCursor + 8) != size) _invalid();
        localCursor += 12;
      }
      if (localCursor > central) _invalid();
      entries[name] = (offset: payload, compressed: compressed, size: size, method: method, crc: crc, directory: directory);
    }
    if (cursor != end || localCursor != central) _invalid();
    for (final path in paths.keys) {
      var slash = path.indexOf('/');
      while (slash >= 0) {
        if (paths[path.substring(0, slash)] == false) _invalid();
        slash = path.indexOf('/', slash + 1);
      }
    }
    return entries;
  }

  Uint8List? readFile(String path) {
    checkCharacterArchivePath(path);
    final entry = _entries[path];
    if (entry == null || entry.directory) return null;
    final output = _BoundedOutput(entry.size);
    final payload = Uint8List.sublistView(_bytes, entry.offset, entry.offset + entry.compressed);
    if (entry.method == 0) {
      output.writeBytes(payload);
    } else {
      final input = InputStream(payload);
      Inflate.stream(input, output);
      if (!input.isEOS) _invalid();
    }
    final content = Uint8List.fromList(output.getBytes());
    if (content.length != entry.size || getCrc32(content) != entry.crc) _invalid();
    return content;
  }
}

final class _BoundedOutput extends OutputStream {
  _BoundedOutput(this.limit) : super(size: max(1, limit));
  final int limit;
  void _check(int count) { if (count < 0 || count > limit - length) _tooLarge(); }
  @override
  void writeByte(int value) { _check(1); super.writeByte(value); }
  @override
  void writeBytes(List<int> bytes, [int? len]) { _check(len ?? bytes.length); super.writeBytes(bytes, len); }
  @override
  void writeInputStream(InputStreamBase stream) { _check(stream.length); super.writeInputStream(stream); }
  @override
  List<int> subset(int start, [int? end]) {
    final from = start < 0 ? length + start : start;
    final to = end == null ? length : end < 0 ? length + end : end;
    if (start >= 0 || from < 0 || to < from || to > length) _invalid();
    return super.subset(start, end);
  }
}

Never _tooLarge() => throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
Never _invalid() => throw const CharacterImportException(CharacterImportIssue.invalidCard);
