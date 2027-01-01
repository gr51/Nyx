// 以文档私有句柄和固定 Base64 帧分块传输完整二进制，普通 JSON 消息配额保持不变。
part of 'nyx_plugin_script_bridge.dart';

final class _ScriptByteTransfers {
  static const marker = r'$nyxBytes';
  static const inlineBytes = 32 * 1024;
  // 本地文档一次读完；分块只作为异常大文件的兜底。
  static const readChunkBytes = 8 * 1024 * 1024;
  static const writeChunkBytes = 8 * 1024 * 1024;
  final _entries = <String, _ScriptByteTransfer>{};
  int _sequence = 0;

  Object encode(List<int> bytes) {
    if (bytes is! Uint8List && bytes.any((value) => value < 0 || value > 255)) {
      throw _failure('invalid_arguments');
    }
    if (bytes.length <= inlineBytes) return List<int>.of(bytes);
    return _add(bytes.length, bytes: Uint8List.fromList(bytes));
  }

  // 新编码的缓冲区由传输句柄独占。
  Object takeEncoded(Uint8List bytes) {
    if (bytes.length <= inlineBytes) return List<int>.of(bytes);
    return _add(bytes.length, bytes: bytes);
  }

  Map<String, Object?> _add(int length, {Uint8List? bytes}) {
    if (length < 0 || length > 9007199254740991) {
      throw _failure('invalid_arguments');
    }
    final id = 'bytes-${++_sequence}';
    final entry = _ScriptByteTransfer(length, bytes: bytes);
    _entries[id] = entry;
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
    return true;
  }

  Object? dispatch(String operation, Map<String, Object?> args) {
    if (operation == 'bytes.open') {
      final length = _integer(args, 'length');
      if (length == null) throw _failure('invalid_arguments');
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
      final end = (offset + readChunkBytes).clamp(0, entry.length);
      final data = base64Encode(
        Uint8List.sublistView(entry.bytes!, offset, end),
      );
      entry.offset = end;
      return {'data': data, 'offset': end, 'done': end == entry.length};
    }
    if (operation == 'bytes.write' && entry.upload) {
      final data = _string(args, 'data');
      if (data.length > ((writeChunkBytes + 2) ~/ 3) * 4) {
        throw _failure('invalid_arguments');
      }
      final bytes = base64Decode(data);
      if (bytes.length > writeChunkBytes ||
          (bytes.isEmpty && entry.offset < entry.length) ||
          entry.offset + bytes.length > entry.length) {
        throw _failure('invalid_arguments');
      }
      entry.chunks!.add(bytes);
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
            entry.offset != entry.length ||
            value['length'] != entry.length) {
          throw _failure('invalid_arguments');
        }
        _remove(id);
        return entry.chunks!.takeBytes();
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
  _ScriptByteTransfer(this.length, {this.bytes})
    : chunks = bytes == null ? BytesBuilder(copy: false) : null;

  final int length;
  final Uint8List? bytes;
  final BytesBuilder? chunks;
  bool get upload => chunks != null;
  int offset = 0;
  Timer? timer;
}
