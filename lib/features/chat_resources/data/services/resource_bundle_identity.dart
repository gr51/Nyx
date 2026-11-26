// 为备份副本及全部嵌套项分配新身份，保留原始文本并取消正则启用状态。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'resource_bundle_mapper.dart';
import 'resource_catalog_mapper.dart';

List<CatalogResource> freshBundleDrafts(
  ResourceCatalogSnapshot incoming,
  ResourceCatalogSnapshot current,
) {
  final reserved = <String>{};
  for (final catalog in [incoming, current]) {
    for (final kind in ResourceKind.values) {
      for (final resource in catalog.resources(kind)) {
        reserved.add(resource.id);
        if (resource is Preset) {
          reserved.addAll(resource.prompts.map((prompt) => prompt.id));
          reserved.addAll(resource.stSource?.promptIds ?? const <String>[]);
        }
        if (resource is Worldbook) {
          reserved.addAll(resource.entries.map((entry) => entry.id));
        }
      }
    }
  }
  String fresh() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = newOpaqueId();
      if (reserved.add(id)) {
        return id;
      }
    }
    throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
  }

  final document = jsonDecode(
    utf8.decode(ResourceCatalogMapper.encode(incoming)),
  ) as Map<String, dynamic>;
  document['defaultPresetId'] = null;
  for (final key in ResourceBundleMapper.resourceKeys) {
    for (final resource
        in (document[key] as List).cast<Map<String, dynamic>>()) {
      resource['id'] = fresh();
      if (key == 'regexRules') {
        resource['enabled'] = false;
      }
      final childKey = switch (key) {
        'presets' => 'prompts',
        'worldbooks' => 'entries',
        _ => null,
      };
      if (childKey != null) {
        final ids = <String, String>{};
        for (final child
            in (resource[childKey] as List).cast<Map<String, dynamic>>()) {
          final oldId = child['id'] as String;
          final newId = fresh();
          ids[oldId] = newId;
          child['id'] = newId;
        }
        final source = resource['stSource'];
        if (key == 'presets' && source is Map<String, dynamic>) {
          source['promptIds'] = [
            for (final oldId in (source['promptIds'] as List).cast<String>())
              ids.putIfAbsent(oldId, fresh),
          ];
        }
      }
    }
  }
  final copied = ResourceCatalogMapper.decode(
    utf8.encode(jsonEncode(document)),
  );
  return List.unmodifiable([
    for (final kind in ResourceKind.values)
      for (final resource in copied.resources(kind)) resource.withRevision(0),
  ]);
}
