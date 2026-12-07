// 将 Tavern 兼容资源访问适配到 Nyx 公共插件资源 owner，保留真实 CAS 与作用域。
import 'dart:convert';

import 'package:nyx/features/plugins/data/services/nyx_plugin_resource_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

final class TavernPublicResourceOwner extends ResourceCatalogRepository {
  TavernPublicResourceOwner(
    this.resources, {
    this.scope = NyxResourceScope.global,
  });

  final NyxPluginResources resources;
  final NyxResourceScope scope;

  Future<ResourceCatalogSnapshot> _readScope(NyxResourceScope scope) async {
    final catalog = await resources.catalog(scope: scope);
    final summaries = catalog['resources'];
    if (summaries is! List) throw const FormatException('资源目录缺少摘要');
    final values = <ResourceKind, List<CatalogResource>>{};
    for (final kind in NyxResourceKind.values) {
      final documents = <CatalogResource>[];
      for (final summary in summaries) {
        if (summary is! Map<String, Object?>) {
          throw const FormatException('资源摘要无效');
        }
        if (summary['kind'] != kind.name) continue;
        final id = summary['id'];
        if (id is! String) throw const FormatException('资源摘要缺少 id');
        final document = await resources.get(kind, id, scope: scope);
        if (document == null ||
            document.catalogRevision != catalog['catalogRevision'] ||
            document.revision != summary['revision'] ||
            document.id != id) {
          throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
        }
        documents.add(NyxPluginResourceMapper.decode(kind, document.content));
      }
      values[NyxPluginResourceMapper.catalogKind(kind)] = documents;
    }
    // 多次公开读取不能拼接不同代际；会话修订同时捕获选择和角色投影变化。
    final latest = await resources.catalog(scope: scope);
    if (jsonEncode(latest) != jsonEncode(catalog)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    return ResourceCatalogSnapshot(
      revision: (catalog['revision'] ?? catalog['catalogRevision']) as int,
      defaultPresetId: catalog['defaultPresetId'] as String?,
      defaultWorldbookIds: (catalog['defaultWorldbookIds'] as List? ?? const [])
          .cast<String>(),
      characterWorldbookBindings: {
        for (final entry
            in (catalog['characterWorldbookBindings']
                        as Map<String, Object?>? ??
                    const {})
                .entries)
          entry.key: CharacterWorldbookBinding(
            primaryId:
                (entry.value as Map<String, Object?>)['primaryId'] as String?,
            additionalIds:
                ((entry.value as Map<String, Object?>)['additionalIds'] as List)
                    .cast<String>(),
          ),
      },
      presets: values[ResourceKind.preset]!.whereType<Preset>().toList(),
      worldbooks: values[ResourceKind.worldbook]!
          .whereType<Worldbook>()
          .toList(),
      regexRules: values[ResourceKind.regex]!.whereType<RegexRule>().toList(),
    );
  }

  @override
  Future<ResourceCatalogSnapshot> load() => _readScope(scope);

  @override
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) async =>
      (await _readScope(NyxResourceScope.session))
          .copyWith(projectedCharacterId: () => characterId);

  @override
  Future<ResourceCatalogSnapshot> projectForCharacter(
    ResourceCatalogSnapshot snapshot, {
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) async => snapshot.copyWith(projectedCharacterId: () => characterId);

  Future<int> _writeRevision(int expectedRevision) async {
    final catalog = await resources.catalog(scope: scope);
    if ((catalog['revision'] ?? catalog['catalogRevision']) !=
        expectedRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    return catalog['catalogRevision'] as int;
  }

  Future<NyxPluginResourceDocument> _create(
    CatalogResource resource,
    NyxResourceScope scope,
    int revision,
  ) => resources.create(
    _kind(resource),
    NyxPluginResourceMapper.encode(resource),
    scope: scope,
    expectedCatalogRevision: revision,
  );

  NyxResourceKind _kind(CatalogResource resource) => switch (resource) {
    Preset() => NyxResourceKind.preset,
    Worldbook() => NyxResourceKind.worldbook,
    RegexRule() => NyxResourceKind.regex,
    _ => throw UnsupportedError('不支持的资源类型'),
  };

  @override
  Future<ResourceCatalogSnapshot> addGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) async {
    final revision = await _writeRevision(expectedRevision);
    checkCurrent();
    await _create(resource, scope, revision);
    checkCurrent();
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) async {
    final current = await load();
    final revision = await _writeRevision(current.revision);
    await _create(resource, scope, revision);
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> updateGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final revision = await _writeRevision(expectedRevision);
    checkCurrent();
    await resources.update(
      _kind(resource),
      resource.id,
      NyxPluginResourceMapper.encode(resource),
      scope: scope,
      expectedRevision: resource.revision,
      expectedCatalogRevision: revision,
    );
    checkCurrent();
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> update(CatalogResource resource) async {
    final current = await load();
    final revision = await _writeRevision(current.revision);
    await resources.update(
      _kind(resource),
      resource.id,
      NyxPluginResourceMapper.encode(resource),
      scope: scope,
      expectedRevision: resource.revision,
      expectedCatalogRevision: revision,
    );
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> deleteGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final revision = await _writeRevision(expectedRevision);
    checkCurrent();
    await resources.delete(
      _kind(resource),
      resource.id,
      scope: scope,
      expectedRevision: resource.revision,
      expectedCatalogRevision: revision,
    );
    checkCurrent();
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) async {
    final current = await load();
    final revision = await _writeRevision(current.revision);
    await resources.delete(
      _kind(resource),
      resource.id,
      scope: scope,
      expectedRevision: resource.revision,
      expectedCatalogRevision: revision,
    );
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  }) async {
    final revision = await _writeRevision(expectedRevision);
    await resources.setDefaultPreset(id, expectedCatalogRevision: revision);
    return load();
  }

  @override
  Future<ResourceCatalogSnapshot> setDefaultPresetGuarded(
    String? id, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    final revision = await _writeRevision(expectedRevision);
    checkCurrent();
    await resources.setDefaultPreset(id, expectedCatalogRevision: revision);
    checkCurrent();
    return load();
  }
}
