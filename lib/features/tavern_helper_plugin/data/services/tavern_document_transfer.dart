// 为兼容插件分块传输完整资源文档，保留读取基线并在提交时交还原生存储服务。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

final class TavernDocumentSnapshot {
  const TavernDocumentSnapshot(this.value, {this.baseline});

  final Object? value;
  final Object? baseline;
}

typedef TavernDocumentReader = Future<TavernDocumentSnapshot> Function(
  String kind,
  String id,
);
typedef TavernDocumentWriter = Future<Map<String, Object?>?> Function(
  String kind,
  String id,
  Object? value,
  Object? baseline,
);

/// 单个宿主实例持有分块与基线；大文档不进入普通 RPC 的 JSON 信封。
final class TavernDocumentTransfer {
  static const chunkChars = 16 * 1024;
  static const maxDocumentChars = 64 * 1024 * 1024;
  static const _maxRetainedChars = 128 * 1024 * 1024;
  final _reads = <String, _ReadDocument>{};
  final _writes = <String, _WriteDocument>{};
  bool _closed = false;

  Future<Object?> dispatch(
    Map<String, Object?> params, {
    required String documentId,
    required bool Function() isCurrent,
    required TavernDocumentReader read,
    required TavernDocumentWriter write,
  }) async {
    void check() {
      if (_closed || !isCurrent()) throw StateError('stale');
    }

    check();
    _prune();
    switch (params['op']) {
      case 'read':
        final (kind, id) = _target(params);
        final result = await read(kind, id);
        check();
        final encoded = jsonEncode(result.value);
        _admit(encoded.length);
        final handle = newOpaqueId();
        final entry = _ReadDocument(
          documentId,
          kind,
          id,
          encoded,
          result.baseline,
        );
        _reads[handle] = entry;
        return _page(handle, entry, 0);
      case 'readChunk':
        final handle = _handle(params);
        final entry = _reads[handle];
        if (entry == null || entry.documentId != documentId) {
          throw StateError('stale');
        }
        final offset = params['offset'];
        if (offset is! int || offset < 0 || offset > entry.encoded.length) {
          throw StateError('invalid');
        }
        return _page(handle, entry, offset);
      case 'writeBegin':
        final (kind, id) = _target(params);
        final total = params['total'];
        if (total is! int || total <= 0 || total > maxDocumentChars) {
          throw StateError('limit');
        }
        _admit(total);
        final expectedHandle = params['expectedHandle'];
        final baseline = expectedHandle is String
            ? _reads[expectedHandle]
            : null;
        if (expectedHandle != null &&
            (baseline == null ||
                baseline.documentId != documentId ||
                baseline.kind != kind ||
                baseline.id != id)) {
          throw StateError('stale');
        }
        final handle = newOpaqueId();
        _writes[handle] = _WriteDocument(
          documentId,
          kind,
          id,
          total,
          baseline?.baseline,
        );
        return {'handle': handle};
      case 'writeChunk':
        final handle = _handle(params);
        final entry = _writes[handle];
        if (entry == null || entry.documentId != documentId) {
          throw StateError('stale');
        }
        final offset = params['offset'];
        final chunk = params['chunk'];
        if (offset != entry.offset ||
            chunk is! String ||
            chunk.isEmpty ||
            chunk.length > chunkChars ||
            entry.offset + chunk.length > entry.total) {
          throw StateError('invalid');
        }
        entry.chunks.add(chunk);
        entry.offset += chunk.length;
        entry.touch();
        return {'nextOffset': entry.offset};
      case 'writeCommit':
        final handle = _handle(params);
        final entry = _writes[handle];
        if (entry == null || entry.documentId != documentId) {
          throw StateError('stale');
        }
        _writes.remove(handle);
        if (entry.offset != entry.total) throw StateError('invalid');
        final encoded = entry.chunks.join();
        entry.chunks.clear();
        final Object? value;
        try {
          value = jsonDecode(encoded);
        } on FormatException {
          throw StateError('invalid');
        }
        check();
        final result = await write(entry.kind, entry.id, value, entry.baseline);
        check();
        return result ?? {'ok': true};
      case 'release':
        final handle = _handle(params);
        if (_reads[handle]?.documentId == documentId) _reads.remove(handle);
        if (_writes[handle]?.documentId == documentId) _writes.remove(handle);
        return {'ok': true};
      default:
        throw StateError('invalid');
    }
  }

  static (String, String) _target(Map<String, Object?> params) {
    final kind = params['kind'];
    final id = params['id'];
    if (kind is! String ||
        !const {
          'file',
          'character',
          'worldbook',
          'chat',
          'portrait',
          'download',
        }.contains(kind) ||
        id is! String ||
        id.isEmpty ||
        id.length > 4096 ||
        id.contains('\u0000')) {
      throw StateError('invalid');
    }
    return (kind, id);
  }

  static String _handle(Map<String, Object?> params) {
    final value = params['handle'];
    if (value is! String) throw StateError('invalid');
    return value;
  }

  Map<String, Object?> _page(String handle, _ReadDocument entry, int offset) {
    var end = (offset + chunkChars).clamp(0, entry.encoded.length);
    if (end < entry.encoded.length &&
        end > offset &&
        entry.encoded.codeUnitAt(end - 1) >= 0xd800 &&
        entry.encoded.codeUnitAt(end - 1) <= 0xdbff &&
        entry.encoded.codeUnitAt(end) >= 0xdc00 &&
        entry.encoded.codeUnitAt(end) <= 0xdfff) {
      end--;
    }
    entry.touch();
    return {
      'handle': handle,
      'total': entry.encoded.length,
      'chunk': entry.encoded.substring(offset, end),
      'nextOffset': end < entry.encoded.length ? end : null,
    };
  }

  void _admit(int chars) {
    final retained =
        _reads.values.fold<int>(0, (n, e) => n + e.encoded.length) +
        _writes.values.fold<int>(0, (n, e) => n + e.total);
    if (chars > maxDocumentChars ||
        retained + chars > _maxRetainedChars ||
        _reads.length + _writes.length >= 32) {
      throw StateError('limit');
    }
  }

  void _prune() {
    final expiry = DateTime.now().subtract(const Duration(minutes: 10));
    _reads.removeWhere((_, entry) => entry.updated.isBefore(expiry));
    _writes.removeWhere((_, entry) => entry.updated.isBefore(expiry));
  }

  void close() {
    _closed = true;
    _reads.clear();
    _writes.clear();
  }
}

abstract class _Document {
  _Document(this.documentId, this.kind, this.id, this.baseline);
  final String documentId;
  final String kind;
  final String id;
  final Object? baseline;
  DateTime updated = DateTime.now();
  void touch() => updated = DateTime.now();
}

final class _ReadDocument extends _Document {
  _ReadDocument(
    String documentId,
    String kind,
    String id,
    this.encoded,
    Object? baseline,
  ) : super(documentId, kind, id, baseline);
  final String encoded;
}

final class _WriteDocument extends _Document {
  _WriteDocument(
    String documentId,
    String kind,
    String id,
    this.total,
    Object? baseline,
  ) : super(documentId, kind, id, baseline);
  final int total;
  final chunks = <String>[];
  int offset = 0;
}
