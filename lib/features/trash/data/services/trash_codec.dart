// 编解码回收站轻索引与不可变 JSON 分块，完整保留原始资源快照及容量边界。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/library/data/services/character_native_script_document.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';

final class TrashIndexEntry {
  const TrashIndexEntry({
    required this.item,
    required this.token,
    required this.digest,
    required this.payloadBytes,
    required this.itemBytes,
    required this.chunkCount,
  });

  // 索引只携带元数据；对外返回前必须加载完整 payload。
  final TrashItem item;
  final String token;
  final String digest;
  final int payloadBytes;
  final int itemBytes;
  final int chunkCount;
}

abstract final class TrashCodec {
  static const maxItems = 500;
  static const maxBytes = 32 * 1024 * 1024;
  static const maxPayloadBytes = 4 * 1024 * 1024;
  // 卡片快照除既有正文预算外，完整容纳原生脚本侧车的 Base64 信封。
  static const maxCharacterPayloadBytes =
      maxPayloadBytes + CharacterNativeScriptDocument.maxDocumentBytes;
  static int _payloadLimit(TrashItemCategory category) =>
      category == TrashItemCategory.character
      ? maxCharacterPayloadBytes
      : maxPayloadBytes;
  static const chunkBytes = 640 * 1024;
  static const _envelope = '{"version":1,"items":[]}';
  static const _payloadField = ',"payload":';
  static final _hex = RegExp(r'^[a-f0-9]{64}$');
  static final _token = RegExp(r'^[a-f0-9]{32}$');

  static Map<String, Object?> _metadata(TrashItem item) => {
    'id': item.id,
    'category': item.category.name,
    'originalId': item.originalId,
    'title': item.title,
    'deletedAt': item.deletedAt.toIso8601String(),
  };

  static int _itemSize(TrashItem item, int payloadBytes) =>
      utf8.encode(jsonEncode(_metadata(item))).length +
      _payloadField.length +
      payloadBytes;

  static TrashItem decodeItem(Object? value) {
    final raw = strictObject(value, const {
      'id',
      'category',
      'originalId',
      'title',
      'deletedAt',
      'payload',
    });
    final categories = TrashItemCategory.values.where(
      (entry) => entry.name == raw['category'],
    );
    if (raw['id'] is! String ||
        raw['originalId'] is! String ||
        raw['title'] is! String ||
        raw['deletedAt'] is! String ||
        raw['payload'] is! Map<String, dynamic> ||
        categories.length != 1) {
      throw const FormatException('Invalid trash item');
    }
    final deletedAt = DateTime.parse(raw['deletedAt'] as String);
    if (!deletedAt.isUtc) {
      throw const FormatException('Trash timestamp must be UTC');
    }
    return TrashItem(
      id: raw['id'] as String,
      category: categories.single,
      originalId: raw['originalId'] as String,
      title: raw['title'] as String,
      deletedAt: deletedAt,
      payload: Map<String, Object?>.from(raw['payload'] as Map),
    );
  }

  static List<TrashItem> decodeLegacy(Uint8List? bytes) {
    if (bytes == null) return const [];
    final raw = strictObject(
      decodeStrictJson(bytes, maxBytes: maxBytes),
      const {'version', 'items'},
    );
    if (raw['version'] != 1 ||
        raw['items'] is! List ||
        (raw['items'] as List).length > maxItems) {
      throw const FormatException('Invalid trash document');
    }
    final items = (raw['items'] as List).map(decodeItem).toList();
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('Duplicate trash item id');
    }
    return items;
  }

  static ({TrashIndexEntry entry, Uint8List payload}) prepare(
    TrashItem item,
    String token,
  ) {
    final payload = Uint8List.fromList(utf8.encode(jsonEncode(item.payload)));
    final limit = _payloadLimit(item.category);
    if (payload.length > limit) {
      throw const DocumentTooLargeException();
    }
    // 旧文档在 payload 外还有文档对象、条目数组和条目对象三层。
    decodeStrictJson(payload, maxBytes: limit, maxDepth: 13);
    return (
      entry: TrashIndexEntry(
        item: item,
        token: token,
        digest: sha256.convert(payload).toString(),
        payloadBytes: payload.length,
        itemBytes: _itemSize(item, payload.length),
        chunkCount: (payload.length + chunkBytes - 1) ~/ chunkBytes,
      ),
      payload: payload,
    );
  }

  static Map<String, Object?> encodeIndex(TrashIndexEntry entry) => {
    'version': 1,
    ..._metadata(entry.item),
    'token': entry.token,
    'digest': entry.digest,
    'payloadBytes': entry.payloadBytes,
    'itemBytes': entry.itemBytes,
    'chunkCount': entry.chunkCount,
  };

  static TrashIndexEntry decodeIndex(Map<String, Object?> document) {
    final raw = strictObject(document, const {
      'version',
      'id',
      'category',
      'originalId',
      'title',
      'deletedAt',
      'token',
      'digest',
      'payloadBytes',
      'itemBytes',
      'chunkCount',
    });
    final token = raw['token'];
    final digest = raw['digest'];
    final payloadBytes = raw['payloadBytes'];
    final itemBytes = raw['itemBytes'];
    final chunkCount = raw['chunkCount'];
    if (raw['version'] is! int ||
        raw['version'] != 1 ||
        token is! String ||
        digest is! String ||
        _token.stringMatch(token) != token ||
        _hex.stringMatch(digest) != digest ||
        payloadBytes is! int ||
        payloadBytes < 2 ||
        payloadBytes > maxCharacterPayloadBytes ||
        itemBytes is! int ||
        itemBytes < payloadBytes ||
        itemBytes > maxBytes ||
        chunkCount is! int ||
        chunkCount != (payloadBytes + chunkBytes - 1) ~/ chunkBytes) {
      throw const FormatException('Invalid trash SQLite index');
    }
    final item = decodeItem({
      for (final key in const [
        'id',
        'category',
        'originalId',
        'title',
        'deletedAt',
      ])
        key: raw[key],
      'payload': <String, Object?>{},
    });
    if (payloadBytes > _payloadLimit(item.category) ||
        itemBytes != _itemSize(item, payloadBytes)) {
      throw const FormatException('Invalid trash index byte count');
    }
    return TrashIndexEntry(
      item: item,
      token: token,
      digest: digest,
      payloadBytes: payloadBytes,
      itemBytes: itemBytes,
      chunkCount: chunkCount,
    );
  }

  static void checkCapacity(Iterable<TrashIndexEntry> entries) {
    var count = 0;
    // 旧信封的 ASCII 长度与 UTF-8 字节数相同；每两条之间另加一个逗号。
    var bytes = _envelope.length;
    for (final entry in entries) {
      if (count++ != 0) bytes++;
      bytes += entry.itemBytes;
    }
    if (count > maxItems || bytes > maxBytes) {
      throw const DocumentTooLargeException();
    }
  }

  static Map<String, Object?> encodeChunk(
    TrashIndexEntry entry,
    Uint8List payload,
    int index,
  ) {
    final start = index * chunkBytes;
    final end = start + chunkBytes < payload.length
        ? start + chunkBytes
        : payload.length;
    return {
      'version': 1,
      'token': entry.token,
      'index': index,
      'data': base64Encode(payload.sublist(start, end)),
    };
  }

  static Uint8List decodeChunk(
    Map<String, Object?> document,
    TrashIndexEntry entry,
    int index,
  ) {
    final raw = strictObject(document, const {
      'version',
      'token',
      'index',
      'data',
    });
    final data = raw['data'];
    if (raw['version'] is! int ||
        raw['version'] != 1 ||
        raw['token'] != entry.token ||
        raw['index'] is! int ||
        raw['index'] != index ||
        data is! String ||
        data.length > ((chunkBytes + 2) ~/ 3) * 4) {
      throw const FormatException('Invalid trash payload chunk');
    }
    final bytes = base64Decode(data);
    final expected = index == entry.chunkCount - 1
        ? entry.payloadBytes - index * chunkBytes
        : chunkBytes;
    if (bytes.length != expected) {
      throw const FormatException('Invalid trash payload chunk size');
    }
    return bytes;
  }

  static TrashItem restorePayload(TrashIndexEntry entry, Uint8List bytes) {
    if (bytes.length != entry.payloadBytes ||
        sha256.convert(bytes).toString() != entry.digest) {
      throw const FormatException('Trash payload integrity mismatch');
    }
    final payload = decodeStrictJson(
      bytes,
      maxBytes: _payloadLimit(entry.item.category),
      maxDepth: 13,
    );
    return decodeItem({..._metadata(entry.item), 'payload': payload});
  }

  static String indexKey(String id) =>
      'item:${sha256.convert(utf8.encode(jsonEncode(id)))}';
  static String payloadKey(TrashIndexEntry entry, int index) =>
      '${entry.token}:$index';
}
