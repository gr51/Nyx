// 有界解析和校验原始 ST 文档，保留未知 JSON 并拒绝含糊的角色顺序。
import 'dart:convert';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import 'bounded_resource_json.dart';
import 'st_preset_projection.dart';

abstract final class StPresetDocument {
  static const maxNodes = 32768;
  static const maxString = 262144;
  static const maxOrders = 256;
  static const maxIdentifier = 512;

  static Map<String, dynamic> read(List<int> bytes) {
    if (bytes.length > StPresetSource.maxBytes) {
      _large();
    }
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
    var nodes = 0;
    void visit(Object? item) {
      if (++nodes > maxNodes) {
        _large();
      }
      if (item is String && item.length > maxString) {
        _large();
      }
      if (item is Map<String, dynamic>) {
        for (final entry in item.entries) {
          if (entry.key.length > maxIdentifier) {
            _large();
          }
          visit(entry.value);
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
    final prompts = value['prompts'] as List;
    if (prompts.length > ResourceCatalogLimits.prompts) {
      _large();
    }
    var contentLength = 0;
    for (final prompt in prompts) {
      if (prompt is Map<String, dynamic>) {
        final identifier = prompt['identifier'];
        final text = prompt['content'];
        if ((identifier is String && identifier.length > maxIdentifier) ||
            (text is String &&
                text.length > ResourceCatalogLimits.promptContent)) {
          _large();
        }
        if (text is String) {
          contentLength += text.length;
        }
      }
    }
    if (contentLength > ResourceCatalogLimits.presetContent) {
      _large();
    }
    if (!value.containsKey('prompt_order')) {
      return value;
    }
    final orders = value['prompt_order'];
    if (orders is! List) {
      _invalid();
    }
    if (orders.length > maxOrders) {
      _large();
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
      if (entries.length > ResourceCatalogLimits.prompts) {
        _large();
      }
      for (final entry in entries) {
        if (entry is! Map<String, dynamic> ||
            entry['identifier'] is! String ||
            (entry.containsKey('enabled') && entry['enabled'] is! bool)) {
          _invalid();
        }
        if ((entry['identifier'] as String).length > maxIdentifier) {
          _large();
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
    if (source.document.length > StPresetSource.maxBytes) {
      _large();
    }
    return read(utf8.encode(source.document));
  }

  static Never _large() =>
      throw const ResourceImportException(ResourceImportIssue.tooLarge);

  static Never _invalid() =>
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
}
