// 使用单份原子版本文档保存自动过期的有界回收站索引与冻结快照。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

final class LocalTrashRepository implements RecoverableTrashRepository {
  LocalTrashRepository({
    AtomicDocumentFile? document,
    this._clock = DateTime.now,
  }) : _document =
           document ??
           const AtomicDocumentFile(
             fileName: documentFileName,
             maxBytes: maxBytes,
           );

  static const documentFileName = 'nyx-trash-v1.json';
  static const maxItems = 500;
  static const maxBytes = 32 * 1024 * 1024;
  static const maxPayloadBytes = 4 * 1024 * 1024;

  final AtomicDocumentFile _document;
  final DateTime Function() _clock;

  // 恢复回调会进入目标仓储；不能持有删除流程需要的回收站文档锁。
  // 独立路径队列只串行恢复重试，不生成额外的磁盘文件。
  AtomicDocumentFile get _restoreQueue => AtomicDocumentFile(
    fileName: '${_document.fileName}.restore-lock',
    maxBytes: 1,
    documentsDirectory: _document.documentsDirectory,
  );

  @override
  Future<bool> restore(
    String id,
    Future<bool> Function(TrashItem item) restoreItem,
  ) => _restoreQueue.exclusive(() async {
    final item = await _document.exclusive(() async {
      final state = await _read();
      final live = _withoutExpired(state.items, _clock().toUtc());
      final item = live.where((entry) => entry.id == id).firstOrNull;
      if (item == null) {
        await _writeChanged(state, before: state.items, after: live);
      }
      return item;
    });
    if (item == null || !await restoreItem(item)) return false;
    // 重新读取后只移除本条，保留回调期间其他删除写入的快照。
    await permanentlyDelete(id);
    return true;
  });

  @override
  Future<TrashItem> moveToTrash(TrashItem item) =>
      _document.exclusive(() async {
        final state = await _read();
        final now = _clock().toUtc();
        if (item.isExpired(now: now)) {
          throw ArgumentError.value(item.id, 'item', 'Trash item is expired');
        }
        if (state.items.any((existing) => existing.id == item.id)) {
          throw const FormatException('Duplicate trash item id');
        }
        final live = _withoutExpired(state.items, now);
        final next = [...live, item];
        await _writeChanged(state, before: state.items, after: next);
        return item;
      });

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) =>
      _document.exclusive(() async {
        final state = await _read();
        final next = _withoutExpired(state.items, _clock().toUtc());
        await _writeChanged(state, before: state.items, after: next);
        final result =
            next
                .where((item) => category == null || item.category == category)
                .toList()
              ..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
        return List.unmodifiable(result);
      });

  @override
  Future<TrashItem?> takeForRestore(String id) => _document.exclusive(() async {
    final state = await _read();
    final live = _withoutExpired(state.items, _clock().toUtc());
    final index = live.indexWhere((item) => item.id == id);
    if (index < 0) {
      await _writeChanged(state, before: state.items, after: live);
      return null;
    }
    final item = live[index];
    final next = [...live]..removeAt(index);
    await _writeChanged(state, before: state.items, after: next);
    return item;
  });

  @override
  Future<bool> permanentlyDelete(String id) => _document.exclusive(() async {
    final state = await _read();
    final live = _withoutExpired(state.items, _clock().toUtc());
    final index = live.indexWhere((item) => item.id == id);
    if (index < 0) {
      await _writeChanged(state, before: state.items, after: live);
      return false;
    }
    final next = [...live]..removeAt(index);
    await _writeChanged(state, before: state.items, after: next);
    return true;
  });

  @override
  Future<int> cleanExpired({DateTime? now}) => _document.exclusive(() async {
    final state = await _read();
    final next = _withoutExpired(state.items, (now ?? _clock()).toUtc());
    final removed = state.items.length - next.length;
    await _writeChanged(state, before: state.items, after: next);
    return removed;
  });

  Future<_TrashState> _read() async {
    final bytes = await _document.read();
    if (bytes == null) return const _TrashState(null, []);
    final raw = strictObject(
      decodeStrictJson(bytes, maxBytes: maxBytes),
      const {'version', 'items'},
    );
    if (raw['version'] != 1 ||
        raw['items'] is! List ||
        (raw['items'] as List).length > maxItems) {
      throw const FormatException('Invalid trash document');
    }
    final items = (raw['items'] as List).map(_decodeItem).toList();
    if (items.map((item) => item.id).toSet().length != items.length) {
      throw const FormatException('Duplicate trash item id');
    }
    _checkLimits(items);
    return _TrashState(bytes, List.unmodifiable(items));
  }

  static TrashItem _decodeItem(Object? value) {
    final map = strictObject(value, const {
      'id',
      'category',
      'originalId',
      'title',
      'deletedAt',
      'payload',
    });
    final category = TrashItemCategory.values.where(
      (entry) => entry.name == map['category'],
    );
    if (map['id'] is! String ||
        map['originalId'] is! String ||
        map['title'] is! String ||
        map['deletedAt'] is! String ||
        map['payload'] is! Map ||
        category.length != 1) {
      throw const FormatException('Invalid trash item');
    }
    final deletedAt = DateTime.parse(map['deletedAt'] as String);
    if (!deletedAt.isUtc) {
      throw const FormatException('Trash timestamp must be UTC');
    }
    return TrashItem(
      id: map['id'] as String,
      category: category.single,
      originalId: map['originalId'] as String,
      title: map['title'] as String,
      deletedAt: deletedAt,
      payload: _objectMap(map['payload']),
    );
  }

  static Map<String, Object?> _objectMap(Object? value) {
    if (value is! Map) throw const FormatException('Invalid object');
    final result = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw const FormatException('Invalid object key');
      }
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  static List<TrashItem> _withoutExpired(List<TrashItem> items, DateTime now) =>
      items.where((item) => !item.isExpired(now: now)).toList();

  Future<void> _writeChanged(
    _TrashState state, {
    required List<TrashItem> before,
    required List<TrashItem> after,
  }) async {
    if (before.length == after.length &&
        before.indexed.every((entry) => identical(entry.$2, after[entry.$1]))) {
      return;
    }
    await _write(state.bytes, after);
  }

  static void _checkLimits(List<TrashItem> items) {
    if (items.length > maxItems) {
      throw const DocumentTooLargeException();
    }
    for (final item in items) {
      if (utf8.encode(jsonEncode(item.payload)).length > maxPayloadBytes) {
        throw const DocumentTooLargeException();
      }
    }
    final bytes = utf8.encode(
      jsonEncode({'version': 1, 'items': _encode(items)}),
    );
    if (bytes.length > maxBytes) {
      throw const DocumentTooLargeException();
    }
    // The exact candidate must be readable back with the same strict decoder.
    decodeStrictJson(bytes, maxBytes: maxBytes);
  }

  Future<void> _write(Uint8List? expected, List<TrashItem> items) async {
    _checkLimits(items);
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode({'version': 1, 'items': _encode(items)})),
    );
    await _document.replace(expected: expected, next: bytes);
  }

  static List<Map<String, Object?>> _encode(List<TrashItem> items) => [
    for (final item in items)
      {
        'id': item.id,
        'category': item.category.name,
        'originalId': item.originalId,
        'title': item.title,
        'deletedAt': item.deletedAt.toIso8601String(),
        'payload': item.payload,
      },
  ];
}

final class _TrashState {
  const _TrashState(this.bytes, this.items);

  final Uint8List? bytes;
  final List<TrashItem> items;
}
