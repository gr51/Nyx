// 严格映射仅含四类共享资源的原生备份，复用目录版本迁移且不包含默认选择和执行授权。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'catalog_json.dart';
import 'resource_catalog_mapper.dart';

abstract final class ResourceBundleMapper {
  static const format = 'nyx-resource-catalog';
  static const version = 1;
  static const maxBytes = ResourceCatalogMapper.maxBytes;
  static const resourceKeys = [
    'presets',
    'worldbooks',
    'regexRules',
    'quickPhrases',
  ];
  static Uint8List encode(ResourceCatalogSnapshot catalog) {
    ResourceCatalogMapper.validate(catalog);
    final projected = ResourceCatalogSnapshot(
      revision: 1,
      presets: [for (final r in catalog.presets) r.withRevision(1)],
      worldbooks: [for (final r in catalog.worldbooks) r.withRevision(1)],
      regexRules: [for (final r in catalog.regexRules) r.withRevision(1)],
      quickPhrases: [for (final r in catalog.quickPhrases) r.withRevision(1)],
    );
    final native = jsonDecode(
      utf8.decode(ResourceCatalogMapper.encode(projected)),
    ) as Map<String, dynamic>;
    final bytes = utf8.encode(
      jsonEncode({
        'format': format,
        'version': version,
        'catalogVersion': ResourceCatalogMapper.version,
        for (final key in resourceKeys) key: native[key],
      }),
    );
    if (bytes.length > maxBytes) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    return Uint8List.fromList(bytes);
  }

  static ResourceCatalogSnapshot decode(List<int> bytes) {
    try {
      final root = jsonObject(ResourceCatalogMapper.decodeJson(bytes), {
        'format',
        'version',
        'catalogVersion',
        ...resourceKeys,
      });
      final nativeVersion = jsonInt(root, 'catalogVersion');
      if (jsonString(root, 'format') != format ||
          jsonInt(root, 'version') != version ||
          nativeVersion < 6 ||
          nativeVersion > ResourceCatalogMapper.version) {
        throw const ResourceCatalogException(ResourceCatalogIssue.unsupported);
      }
      return ResourceCatalogMapper.decode(
        utf8.encode(
          jsonEncode({
            'version': nativeVersion,
            'revision': 1,
            'defaultPresetId': null,
            for (final key in resourceKeys) key: root[key],
          }),
        ),
      );
    } on ResourceCatalogException {
      rethrow;
    } catch (_) {
      throw const ResourceCatalogException(ResourceCatalogIssue.corrupt);
    }
  }
}
