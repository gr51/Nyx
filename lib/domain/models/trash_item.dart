// 定义可恢复回收站条目、资源分类和不可变的本地快照。
import 'package:nyx/domain/services/opaque_id.dart';

enum TrashItemCategory { session, character, worldbook, regex, preset }

final class TrashItem {
  /// 列表标题有界；完整名称和正文仍保存在 payload 中。
  factory TrashItem.forDeletion({
    required TrashItemCategory category,
    required String originalId,
    required String title,
    required Map<String, Object?> payload,
  }) {
    var label = title.trim().isEmpty ? originalId : title;
    if (label.length > maxTitleLength) {
      final last = label.codeUnitAt(maxTitleLength - 1);
      label = label.substring(
        0,
        last >= 0xd800 && last <= 0xdbff ? maxTitleLength - 1 : maxTitleLength,
      );
    }
    return TrashItem(
      id: 'trash-${newOpaqueId()}',
      category: category,
      originalId: originalId,
      title: label,
      deletedAt: DateTime.now(),
      payload: payload,
    );
  }

  TrashItem({
    required this.id,
    required this.category,
    required this.originalId,
    required this.title,
    required DateTime deletedAt,
    required Map<String, Object?> payload,
  }) : deletedAt = deletedAt.toUtc(),
       payload = _freezeMap(payload, const []) {
    if (id.trim().isEmpty || id.length > maxIdLength) {
      throw ArgumentError.value(id, 'id', 'Invalid trash item id');
    }
    if (originalId.trim().isEmpty || originalId.length > maxOriginalIdLength) {
      throw ArgumentError.value(
        originalId,
        'originalId',
        'Invalid original resource id',
      );
    }
    if (title.trim().isEmpty || title.length > maxTitleLength) {
      throw ArgumentError.value(title, 'title', 'Invalid trash item title');
    }
  }

  static const retention = Duration(days: 30);
  static const maxIdLength = 128;
  static const maxOriginalIdLength = 256;
  static const maxTitleLength = 512;

  final String id;
  final TrashItemCategory category;
  final String originalId;
  final String title;
  final DateTime deletedAt;
  final Map<String, Object?> payload;

  bool isExpired({DateTime? now}) =>
      !(now ?? DateTime.now()).toUtc().isBefore(deletedAt.add(retention));

  static Map<String, Object?> _freezeMap(
    Map<Object?, Object?> source,
    List<Object> ancestors,
  ) {
    if (ancestors.any((entry) => identical(entry, source))) {
      throw ArgumentError('Cyclic trash payload');
    }
    final nextAncestors = [...ancestors, source];
    final frozen = <String, Object?>{};
    for (final entry in source.entries) {
      final key = entry.key;
      if (key is! String) {
        throw ArgumentError('Trash payload keys must be strings');
      }
      frozen[key] = _freezeValue(entry.value, nextAncestors);
    }
    return Map.unmodifiable(frozen);
  }

  static Object? _freezeValue(Object? value, List<Object> ancestors) =>
      switch (value) {
        Map<Object?, Object?> map => _freezeMap(map, ancestors),
        List<Object?> list => _freezeList(list, ancestors),
        num number when number is double && !number.isFinite =>
          throw ArgumentError('Trash payload numbers must be finite'),
        null || bool() || String() || num() => value,
        _ => throw ArgumentError('Trash payload must contain JSON values'),
      };

  static List<Object?> _freezeList(
    List<Object?> source,
    List<Object> ancestors,
  ) {
    if (ancestors.any((entry) => identical(entry, source))) {
      throw ArgumentError('Cyclic trash payload');
    }
    final nextAncestors = [...ancestors, source];
    return List.unmodifiable(
      source.map((value) => _freezeValue(value, nextAncestors)),
    );
  }
}
