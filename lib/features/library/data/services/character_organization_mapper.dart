// 映射有版本与容量限制的角色整理文档，拒绝损坏或未知格式以保护原数据。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_organization.dart';

abstract final class CharacterOrganizationMapper {
  static const maxBytes = 2 * 1024 * 1024;
  static const maxEntries = 10000;

  static Map<String, CharacterOrganization> decode(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw const FormatException('Document too large');
    }
    final root = jsonDecode(utf8.decode(bytes));
    if (root is! Map<String, dynamic> ||
        root.length != 2 ||
        root['version'] != 1 ||
        root['characters'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid organization document');
    }
    final entries = root['characters'] as Map<String, dynamic>;
    if (entries.length > maxEntries) {
      throw const FormatException('Too many entries');
    }
    final result = <String, CharacterOrganization>{};
    for (final entry in entries.entries) {
      final value = entry.value;
      if (!CharacterOrganization.validId(entry.key) ||
          value is! Map<String, dynamic> ||
          value.length != 2 ||
          value['favorite'] is! bool ||
          value['tags'] is! List ||
          (value['tags'] as List).any((tag) => tag is! String)) {
        throw const FormatException('Invalid organization entry');
      }
      result[entry.key] = CharacterOrganization(
        isFavorite: value['favorite'] as bool,
        tags: (value['tags'] as List).cast<String>(),
      );
    }
    return Map.unmodifiable(result);
  }

  static Uint8List encode(Map<String, CharacterOrganization> entries) {
    if (entries.length > maxEntries ||
        entries.keys.any((id) => !CharacterOrganization.validId(id))) {
      throw const FormatException('Invalid organization entries');
    }
    final bytes = utf8.encode(
      jsonEncode({
        'version': 1,
        'characters': {
          for (final entry in entries.entries)
            entry.key: {
              'favorite': entry.value.isFavorite,
              'tags': entry.value.tags,
            },
        },
      }),
    );
    if (bytes.length > maxBytes) {
      throw const FormatException('Document too large');
    }
    return bytes;
  }
}
