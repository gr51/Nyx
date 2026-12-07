// 解析和校验原始 ST 文档，保留未知 JSON 并拒绝含糊的角色顺序。
import 'dart:convert';

import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import 'bounded_resource_json.dart';
import 'st_preset_projection.dart';

abstract final class StPresetDocument {
  static Map<String, dynamic> read(List<int> bytes) {
    final Object? value;
    try {
      final text = utf8.decode(bytes);
      value = decodeBoundedResourceJson(text, maxDepth: 8);
    } on ResourceJsonNonFinite {
      _invalid();
    } catch (_) {
      throw const ResourceImportException(ResourceImportIssue.unreadable);
    }
    if (value is! Map<String, dynamic> || value['prompts'] is! List) {
      _invalid();
    }
    void visit(Object? item) {
      if (item is Map<String, dynamic>) {
        for (final child in item.values) {
          visit(child);
        }
      } else if (item is List) {
        for (final child in item) {
          visit(child);
        }
      } else if (item is num && !item.isFinite) {
        _invalid();
      }
    }
    visit(value);
    if (!value.containsKey('prompt_order')) {
      return value;
    }
    final orders = value['prompt_order'];
    if (orders is! List) {
      _invalid();
    }
    final owners = <String>{};
    for (final order in orders) {
      if (order is! Map<String, dynamic>) {
        _invalid();
      }
      final owner = order['character_id'];
      if (owner is! int && owner is! String) {
        _invalid();
      }
      if ('$owner'.length > StPresetSource.maxCharacterId) {
        _large();
      }
      if ('$owner'.isEmpty || !owners.add('$owner')) {
        _invalid();
      }
      final entries = order['order'];
      if (entries is! List) {
        _invalid();
      }
      for (final entry in entries) {
        if (entry is! Map<String, dynamic> ||
            entry['identifier'] is! String ||
            (entry.containsKey('enabled') && entry['enabled'] is! bool)) {
          _invalid();
        }
      }
    }
    return value;
  }

  static StPresetProjection baseline(StPresetSource source) {
    final root = readDocument(source);
    final reserved = {
      for (final item in (root['prompts'] as List).whereType<Map<String, dynamic>>())
        item['identifier'],
    };
    var next = 0;
    String fresh() {
      var id = 'archived-${++next}';
      while (reserved.contains(id)) {
        id = 'archived-${++next}';
      }
      reserved.add(id);
      return id;
    }
    return projectStPreset(
      root,
      name: '归档投影',
      presetId: () => 'archived',
      newId: fresh,
      promptIds: source.promptIds,
      characterId: source.characterId,
      bindingVersion: source.bindingVersion,
    );
  }

  static Map<String, dynamic> readDocument(StPresetSource source) {
    return read(utf8.encode(source.document));
  }

  static Never _large() =>
      throw const ResourceImportException(ResourceImportIssue.tooLarge);

  static Never _invalid() =>
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
}
