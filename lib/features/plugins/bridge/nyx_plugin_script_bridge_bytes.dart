// 以文档私有句柄和有界 Base64 分块传输二进制，不放宽普通 JSON 消息配额。
part of 'nyx_plugin_script_bridge.dart';

final class _ScriptByteTransfers {
  static const marker = r'$nyxBytes';
  static const inlineBytes = 32 * 1024;
  static const readChunkBytes = 144 * 1024;
  // Android 对 bytes.write 开放与回执对称的 240 KiB 帧上限，144 KiB 原始块编码后约 192 KiB。
  static const writeChunkBytes = 144 * 1024;
  static const maxFileBytes = 64 * 1024 * 1024;
  static const maxBufferedBytes = 128 * 1024 * 1024;
  static const maxTransfers = 16;
  final _entries = <String, _ScriptByteTransfer>{};
  int _sequence = 0;
  int _buffered = 0;

  Object encode(List<int> bytes) {
    if (bytes.length > maxFileBytes ||
        (bytes is! Uint8List &&
            bytes.any((value) => value < 0 || value > 255))) {
      throw _failure('response_too_large');
    }
    if (bytes.length <= inlineBytes) return List<int>.of(bytes);
    return _add(bytes.length, bytes: bytes);
  }

  Map<String, Object?> _add(int length, {List<int>? bytes}) {
    if (length < 0 ||
        length > maxFileBytes ||
        _entries.length >= maxTransfers ||
        _buffered + length > maxBufferedBytes) {
      throw _failure('pending_limit');
    }
    final id = 'bytes-${++_sequence}';
    final entry = _ScriptByteTransfer(
      bytes == null ? Uint8List(length) : Uint8List.fromList(bytes),
      upload: bytes == null,
    );
    _entries[id] = entry;
    _buffered += length;
    _touch(id, entry);
    return {marker: id, 'length': length};
  }

  void _touch(String id, _ScriptByteTransfer entry) {
    entry.timer?.cancel();
    entry.timer = Timer(const Duration(seconds: 60), () => _remove(id));
  }

  _ScriptByteTransfer _entry(String id) {
    final entry = _entries[id];
    if (entry == null) throw _failure('invalid_arguments');
    _touch(id, entry);
    return entry;
  }

  bool _remove(String id) {
    final entry = _entries.remove(id);
    if (entry == null) return false;
    entry.timer?.cancel();
    _buffered -= entry.bytes.length;
    return true;
  }

  Object? dispatch(String operation, Map<String, Object?> args) {
    if (operation == 'bytes.open') {
      final length = _integer(args, 'length');
      if (length == null || length < 0 || length > maxFileBytes) {
        throw _failure('invalid_arguments');
      }
      return _add(length);
    }
    final id = _string(args, 'id');
    if (operation == 'bytes.close') return _remove(id);
    final entry = _entry(id);
    final offset = _integer(args, 'offset');
    if (offset == null || offset < 0 || offset != entry.offset) {
      throw _failure('invalid_arguments');
    }
    if (operation == 'bytes.read' && !entry.upload) {
      final end = (offset + readChunkBytes).clamp(0, entry.bytes.length);
      final data = base64Encode(entry.bytes.sublist(offset, end));
      entry.offset = end;
      return {'data': data, 'offset': end, 'done': end == entry.bytes.length};
    }
    if (operation == 'bytes.write' && entry.upload) {
      final data = _string(args, 'data');
      if (data.length > ((writeChunkBytes + 2) ~/ 3) * 4) {
        throw _failure('invalid_arguments');
      }
      final bytes = base64Decode(data);
      if (bytes.length > writeChunkBytes ||
          (bytes.isEmpty && entry.offset < entry.bytes.length) ||
          entry.offset + bytes.length > entry.bytes.length) {
        throw _failure('invalid_arguments');
      }
      entry.bytes.setRange(offset, offset + bytes.length, bytes);
      entry.offset += bytes.length;
      return {'offset': entry.offset};
    }
    throw _failure('invalid_arguments');
  }

  Object? resolve(Object? value, [int depth = 0]) {
    if (depth > 48) throw _failure('invalid_arguments');
    if (value is Map<String, Object?>) {
      if (value.containsKey(marker)) {
        if (value.length != 2 ||
            value[marker] is! String ||
            value['length'] is! int) {
          throw _failure('invalid_arguments');
        }
        final id = value[marker]! as String;
        final entry = _entry(id);
        if (!entry.upload ||
            entry.offset != entry.bytes.length ||
            value['length'] != entry.bytes.length) {
          throw _failure('invalid_arguments');
        }
        _remove(id);
        return entry.bytes;
      }
      return {
        for (final e in value.entries) e.key: resolve(e.value, depth + 1),
      };
    }
    if (value is List) {
      return [for (final item in value) resolve(item, depth + 1)];
    }
    return value;
  }

  void dispose() {
    for (final id in _entries.keys.toList()) {
      _remove(id);
    }
  }
}

final class _ScriptByteTransfer {
  _ScriptByteTransfer(this.bytes, {required this.upload});
  final Uint8List bytes;
  final bool upload;
  int offset = 0;
  Timer? timer;
}
