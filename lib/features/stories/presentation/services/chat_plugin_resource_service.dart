// 将原生插件资源读写交给真实目录与会话 CAS 所有者，默认持久化隔离正文而非修改工坊。
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/plugins/data/services/nyx_plugin_resource_mapper.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import '../../domain/models/chat_resource_selection.dart';
import '../view_models/chat_view_model.dart';

final class ChatPluginResourceService
    implements
        NyxPluginResourceDocumentPorts,
        NyxPluginResourceCollectionPorts,
        NyxPluginCharacterReadPorts,
        NyxPluginResourceSelectionPorts {
  ChatPluginResourceService({
    required this.model,
    required this.checkCurrent,
    this.characterExists,
  });
  final ChatViewModel model;
  final void Function(NyxPluginAccess access) checkCurrent;

  /// Optional synchronous owner lookup, rechecked at final catalog publication.
  /// Without it this chat service admits only its current prompt character.
  final bool Function(String characterId)? characterExists;

  ResourceCatalogRepository get _repository =>
      model.resources ?? (throw UnsupportedError('当前聊天未提供资源目录'));

  ResourceCatalogQueryRepository? get _queryRepository {
    final Object repo = _repository;
    return repo is ResourceCatalogQueryRepository ? repo : null;
  }

  ({
    String sessionId,
    String characterId,
    ChatResourceSelection selection,
    int baseRevision,
    ResourceCatalogSnapshot projected,
  })?
  _sessionCatalogCache;

  Future<ResourceCatalogMeta> _loadMeta(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) async {
    checkCurrent(access);
    final session = model.currentSession!;
    final selection = session.resources;
    final meta = await _queryRepository!.loadMeta();
    checkCurrent(access);
    if (!identical(model.currentSession, session) ||
        (scope == NyxResourceScope.session && session.resources != selection)) {
      throw StateError('stale');
    }
    return meta;
  }

  ResourceCatalogMeta _effectiveMeta(
    ResourceCatalogMeta shared,
    ChatResourceSelection selection,
  ) {
    final overlay = selection.bodyOverrides;
    final hidden = selection.hiddenResourceIds;
    if (overlay == null && hidden.isEmpty) return shared;
    final mergedSummaries = <ResourceItemSummary>[];
    for (final kind in ResourceKind.values) {
      final base = shared.summariesFor(kind);
      final own = overlay?.resources(kind) ?? const <CatalogResource>[];
      var nextPosition = 0;
      for (final item in base) {
        if (hidden.contains(item.id)) continue;
        final override = own.where((entry) => entry.id == item.id).firstOrNull;
        mergedSummaries.add(
          override == null
              ? (
                  id: item.id,
                  kind: item.kind,
                  name: item.name,
                  revision: item.revision,
                  position: nextPosition++,
                )
              : (
                  id: override.id,
                  kind: override.kind,
                  name: override.name,
                  revision: override.revision,
                  position: nextPosition++,
                ),
        );
      }
      for (final entry in own) {
        if (hidden.contains(entry.id) ||
            base.any((item) => item.id == entry.id)) {
          continue;
        }
        mergedSummaries.add((
          id: entry.id,
          kind: entry.kind,
          name: entry.name,
          revision: entry.revision,
          position: nextPosition++,
        ));
      }
    }
    return ResourceCatalogMeta(
      revision: shared.revision > (overlay?.revision ?? 0)
          ? shared.revision
          : (overlay?.revision ?? 0),
      defaultPresetId: hidden.contains(shared.defaultPresetId)
          ? null
          : shared.defaultPresetId,
      defaultWorldbookIds: [
        for (final id in shared.defaultWorldbookIds)
          if (!hidden.contains(id)) id,
      ],
      characterWorldbookBindings: {
        for (final entry in shared.characterWorldbookBindings.entries)
          entry.key: CharacterWorldbookBinding(
            primaryId: hidden.contains(entry.value.primaryId)
                ? null
                : entry.value.primaryId,
            additionalIds: [
              for (final id in entry.value.additionalIds)
                if (!hidden.contains(id)) id,
            ],
          ),
      },
      summaries: mergedSummaries,
    );
  }

  int _metaRevision(ResourceCatalogMeta meta, NyxResourceScope scope) =>
      scope == NyxResourceScope.global
      ? meta.revision
      : model.currentSession!.resources.bodyOverrides?.revision ?? 0;

  List<Map<String, Object?>> _summariesFromMeta(
    ResourceCatalogMeta meta,
    NyxResourceKind kind,
    NyxResourceScope scope,
    int catalogRevision,
  ) => [
    for (final item in meta.summariesFor(
      NyxPluginResourceMapper.catalogKind(kind),
    ))
      {
        'id': item.id,
        'name': item.name,
        'revision': item.revision,
        'kind': kind.name,
        'scope': scope.name,
        'catalogRevision': catalogRevision,
      },
  ];

  Future<Preset> _projectSinglePreset(
    NyxPluginAccess access,
    Preset preset, {
    required String characterId,
    required Object session,
    required ChatResourceSelection selection,
  }) async {
    final projected = await _repository.projectForCharacter(
      ResourceCatalogSnapshot(presets: [preset]),
      characterId: characterId,
      presetId: preset.id,
      useDefaultPreset: false,
    );
    checkCurrent(access);
    if (!identical(model.currentSession, session) ||
        model.currentSession!.resources != selection) {
      throw StateError('stale');
    }
    return projected.presets.first;
  }

  Future<ResourceCatalogSnapshot> _catalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) async {
    checkCurrent(access);
    final session = model.currentSession!;
    final selection = session.resources;
    final characterId = session.promptCharacter.id;
    final base = await _repository.load();
    checkCurrent(access);
    if (!identical(model.currentSession, session) ||
        (scope == NyxResourceScope.session && session.resources != selection)) {
      throw StateError('stale');
    }
    if (scope == NyxResourceScope.global) return base;
    final cached = _sessionCatalogCache;
    if (cached != null &&
        cached.sessionId == session.id &&
        cached.characterId == characterId &&
        cached.selection == selection &&
        cached.baseRevision == base.revision) {
      return cached.projected;
    }
    final merged = selection.effectiveCatalog(base);
    final projected = await _repository.projectForCharacter(
      merged,
      characterId: characterId,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    checkCurrent(access);
    if (!identical(model.currentSession, session) ||
        session.resources != selection) {
      throw StateError('stale');
    }
    _sessionCatalogCache = (
      sessionId: session.id,
      characterId: characterId,
      selection: selection,
      baseRevision: base.revision,
      projected: projected,
    );
    // Overlay presets have already passed through the repository's owner.
    return projected;
  }

  int _revision(ResourceCatalogSnapshot catalog, NyxResourceScope scope) =>
      scope == NyxResourceScope.global
      ? catalog.revision
      : model.currentSession!.resources.bodyOverrides?.revision ?? 0;

  // 目录读写使用合成后的全部候选；当前选中资源由 selection/currentPreset 单独表达。
  List<CatalogResource> _available(
    ResourceCatalogSnapshot catalog,
    NyxResourceKind kind,
  ) => catalog.resources(NyxPluginResourceMapper.catalogKind(kind));

  NyxPluginResourceDocument _document(
    CatalogResource resource,
    NyxResourceKind kind,
    NyxResourceScope scope,
    int revision,
  ) => NyxPluginResourceDocument(
    kind: kind,
    scope: scope,
    catalogRevision: revision,
    content: NyxPluginResourceMapper.encode(resource),
  );

  List<Map<String, Object?>> _summaries(
    ResourceCatalogSnapshot catalog,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) => [
    for (final resource in _available(catalog, kind))
      {
        'id': resource.id,
        'name': resource.name,
        'revision': resource.revision,
        'kind': kind.name,
        'scope': scope.name,
        'catalogRevision': _revision(catalog, scope),
      },
  ];

  @override
  Future<Map<String, Object?>> readResourceCatalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) async {
    if (_queryRepository != null) {
      final shared = await _loadMeta(access, scope);
      final meta = scope == NyxResourceScope.global
          ? shared
          : _effectiveMeta(shared, model.currentSession!.resources);
      final catalogRevision = _metaRevision(meta, scope);
      return {
        'scope': scope.name,
        'catalogRevision': catalogRevision,
        'revision': meta.revision,
        if (scope == NyxResourceScope.session)
          'sessionRevision': model.currentSession!.revision,
        'defaultPresetId': meta.defaultPresetId,
        'defaultWorldbookIds': List<String>.of(meta.defaultWorldbookIds),
        'characterWorldbookBindings': _bindingDocumentsFromMap(
          meta.characterWorldbookBindings,
        ),
        'resources': [
          for (final kind in NyxResourceKind.values)
            ..._summariesFromMeta(meta, kind, scope, catalogRevision),
        ],
      };
    }
    final catalog = await _catalog(access, scope);
    return {
      'scope': scope.name,
      'catalogRevision': _revision(catalog, scope),
      'revision': catalog.revision,
      if (scope == NyxResourceScope.session)
        'sessionRevision': model.currentSession!.revision,
      'defaultPresetId': catalog.defaultPresetId,
      'defaultWorldbookIds': List<String>.of(catalog.defaultWorldbookIds),
      'characterWorldbookBindings': _bindingDocuments(catalog),
      'resources': [
        for (final kind in NyxResourceKind.values)
          ..._summaries(catalog, kind, scope),
      ],
    };
  }

  @override
  Future<List<Map<String, Object?>>> listResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) async {
    if (_queryRepository != null) {
      final shared = await _loadMeta(access, scope);
      final meta = scope == NyxResourceScope.global
          ? shared
          : _effectiveMeta(shared, model.currentSession!.resources);
      return _summariesFromMeta(meta, kind, scope, _metaRevision(meta, scope));
    }
    final catalog = await _catalog(access, scope);
    return _summaries(catalog, kind, scope);
  }

  @override
  Future<NyxPluginResourceDocument?> readResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
  ) async {
    final query = _queryRepository;
    if (query != null) {
      final catalogKind = NyxPluginResourceMapper.catalogKind(kind);
      checkCurrent(access);
      final session = model.currentSession!;
      final selection = session.resources;
      final characterId = session.promptCharacter.id;
      if (scope == NyxResourceScope.global) {
        final meta = await _loadMeta(access, scope);
        final exists = meta.summaries.any(
          (item) => item.id == id && item.kind == catalogKind,
        );
        if (!exists) return null;
        final resource = await query.loadItem(id);
        checkCurrent(access);
        if (!identical(model.currentSession, session)) {
          throw StateError('stale');
        }
        if (resource == null || resource.kind != catalogKind) return null;
        return _document(resource, kind, scope, meta.revision);
      }
      if (selection.hiddenResourceIds.contains(id)) return null;
      var resource = selection.bodyOverrides
          ?.resources(catalogKind)
          .where((item) => item.id == id)
          .firstOrNull;
      if (resource == null) {
        final loaded = await query.loadItem(id);
        checkCurrent(access);
        if (!identical(model.currentSession, session) ||
            session.resources != selection) {
          throw StateError('stale');
        }
        if (loaded == null || loaded.kind != catalogKind) return null;
        resource = loaded;
      }
      if (resource is Preset) {
        String? targetPresetId;
        switch (selection.presetMode) {
          case ChatPresetMode.none:
            targetPresetId = null;
          case ChatPresetMode.selected:
            targetPresetId = selection.presetId;
          case ChatPresetMode.inherit:
            final meta = await _loadMeta(access, scope);
            targetPresetId =
                selection.hiddenResourceIds.contains(meta.defaultPresetId)
                ? null
                : meta.defaultPresetId;
        }
        if (targetPresetId == resource.id) {
          resource = await _projectSinglePreset(
            access,
            resource,
            characterId: characterId,
            session: session,
            selection: selection,
          );
        }
      }
      return _document(
        resource,
        kind,
        scope,
        selection.bodyOverrides?.revision ?? 0,
      );
    }
    final catalog = await _catalog(access, scope);
    final resource = _available(
      catalog,
      kind,
    ).where((item) => item.id == id).firstOrNull;
    return resource == null
        ? null
        : _document(resource, kind, scope, _revision(catalog, scope));
  }

  @override
  Future<List<NyxPluginResourceDocument?>> readResourceDocuments(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<String> ids,
    NyxResourceScope scope,
  ) async {
    if (ids.isEmpty) return const <NyxPluginResourceDocument?>[];
    final query = _queryRepository;
    if (query != null) {
      final catalogKind = NyxPluginResourceMapper.catalogKind(kind);
      checkCurrent(access);
      final session = model.currentSession!;
      final selection = session.resources;
      final characterId = session.promptCharacter.id;
      if (scope == NyxResourceScope.global) {
        final meta = await _loadMeta(access, scope);
        final allowedIds = <String>{
          for (final item in meta.summaries)
            if (item.kind == catalogKind) item.id,
        };
        final fetchIds = <String>{
          for (final id in ids)
            if (allowedIds.contains(id)) id,
        };
        final loaded = fetchIds.isEmpty
            ? const <CatalogResource>[]
            : await query.loadItems(fetchIds);
        checkCurrent(access);
        if (!identical(model.currentSession, session)) {
          throw StateError('stale');
        }
        final byId = <String, CatalogResource>{
          for (final item in loaded)
            if (item.kind == catalogKind) item.id: item,
        };
        return [
          for (final id in ids)
            byId[id] == null
                ? null
                : _document(byId[id]!, kind, scope, meta.revision),
        ];
      }
      final overrideById = <String, CatalogResource>{
        for (final item
            in selection.bodyOverrides?.resources(catalogKind) ??
                const <CatalogResource>[])
          item.id: item,
      };
      final fetchIds = <String>{
        for (final id in ids)
          if (!selection.hiddenResourceIds.contains(id) &&
              !overrideById.containsKey(id))
            id,
      };
      final loaded = fetchIds.isEmpty
          ? const <CatalogResource>[]
          : await query.loadItems(fetchIds);
      checkCurrent(access);
      if (!identical(model.currentSession, session) ||
          session.resources != selection) {
        throw StateError('stale');
      }
      final byId = <String, CatalogResource>{
        ...overrideById,
        for (final item in loaded)
          if (item.kind == catalogKind) item.id: item,
      };
      String? targetPresetId;
      if (kind == NyxResourceKind.preset) {
        switch (selection.presetMode) {
          case ChatPresetMode.none:
            targetPresetId = null;
          case ChatPresetMode.selected:
            targetPresetId = selection.presetId;
          case ChatPresetMode.inherit:
            final meta = await _loadMeta(access, scope);
            targetPresetId =
                selection.hiddenResourceIds.contains(meta.defaultPresetId)
                ? null
                : meta.defaultPresetId;
        }
      }
      final revision = selection.bodyOverrides?.revision ?? 0;
      final results = <NyxPluginResourceDocument?>[];
      for (final id in ids) {
        if (selection.hiddenResourceIds.contains(id)) {
          results.add(null);
          continue;
        }
        var resource = byId[id];
        if (resource == null) {
          results.add(null);
          continue;
        }
        if (resource is Preset && targetPresetId == resource.id) {
          resource = await _projectSinglePreset(
            access,
            resource,
            characterId: characterId,
            session: session,
            selection: selection,
          );
        }
        results.add(_document(resource, kind, scope, revision));
      }
      return results;
    }
    final catalog = await _catalog(access, scope);
    final byId = <String, CatalogResource>{
      for (final item in _available(catalog, kind)) item.id: item,
    };
    final revision = _revision(catalog, scope);
    return [
      for (final id in ids)
        byId[id] == null ? null : _document(byId[id]!, kind, scope, revision),
    ];
  }

  Never _conflict() =>
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);

  Future<({ResourceCatalogSnapshot catalog, CatalogResource resource})> _opened(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope,
    int expectedRevision,
    int expectedCatalogRevision,
  ) async {
    final catalog = await _catalog(access, scope);
    final resource = _available(
      catalog,
      kind,
    ).where((item) => item.id == id).firstOrNull;
    if (_revision(catalog, scope) != expectedCatalogRevision ||
        resource == null ||
        resource.revision != expectedRevision) {
      _conflict();
    }
    return (catalog: catalog, resource: resource);
  }

  /// A new session-local revision cannot equal the inherited resource revision,
  /// otherwise old retry pins could silently resolve to different body text.
  ResourceCatalogSnapshot _bodies(
    ResourceCatalogSnapshot catalog,
    CatalogResource resource, {
    bool delete = false,
  }) {
    final previous = model.currentSession!.resources.bodyOverrides;
    final revision =
        (catalog.revision > (previous?.revision ?? 0)
            ? catalog.revision
            : previous?.revision ?? 0) +
        1;
    if (revision > ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final stored = resource.withRevision(revision);
    final all = <CatalogResource>[
      ...?previous?.presets,
      ...?previous?.worldbooks,
      ...?previous?.regexRules,
    ]..removeWhere((item) => item.id == resource.id);
    if (!delete) all.add(stored);
    final result = ResourceCatalogSnapshot(
      revision: revision,
      presets: all.whereType<Preset>().toList(),
      worldbooks: all.whereType<Worldbook>().toList(),
      regexRules: all.whereType<RegexRule>().toList(),
    );
    ResourceCatalogMapper.validate(result);
    return result;
  }

  Future<void> _commitSession(
    NyxPluginAccess access,
    ChatResourceSelection selection, {
    required int expectedRevision,
    void Function(int committedSessionRevision)? onCommitted,
  }) async {
    checkCurrent(access);
    final session = model.currentSession!;
    if (session.revision != expectedRevision) _conflict();
    final token = model.captureSettings();
    if (token == null) throw StateError('stale');
    bool current() {
      checkCurrent(access);
      return identical(model.currentSession, session) &&
          model.isSettingsCurrent(token);
    }

    await model.commitCardResourceSelection(
      token,
      selection,
      expectedRevision: expectedRevision,
      isCurrent: current,
      onCommitted: onCommitted,
    );
    checkCurrent(access);
  }

  @override
  Future<NyxPluginResourceDocument> createResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    final expectedSessionRevision = model.currentSession!.revision;
    if (content.containsKey('revision') && content['revision'] != 0) {
      throw ArgumentError('新建资源 revision 必须为 0');
    }
    final draft = NyxPluginResourceMapper.draft(kind, {
      ...content,
      'id': content['id'] ?? newOpaqueId(),
    });
    if (scope == NyxResourceScope.global) {
      final catalog = await _repository.addGuarded(
        draft,
        expectedRevision: expectedCatalogRevision,
        checkCurrent: () => checkCurrent(access),
      );
      checkCurrent(access);
      return _document(
        catalog.resources(draft.kind).firstWhere((item) => item.id == draft.id),
        kind,
        scope,
        catalog.revision,
      );
    }
    final catalog = await _catalog(access, scope);
    final selection = model.currentSession!.resources;
    if (_revision(catalog, scope) != expectedCatalogRevision ||
        selection.hiddenResourceIds.contains(draft.id) ||
        ResourceKind.values.any(
          (type) => catalog.resources(type).any((item) => item.id == draft.id),
        )) {
      _conflict();
    }
    final bodies = _bodies(catalog, draft);
    final bound = switch (kind) {
      NyxResourceKind.preset => selection.withPreset(
        ChatPresetMode.selected,
        draft.id,
      ),
      NyxResourceKind.worldbook => selection.withIds(ResourceKind.worldbook, [
        ...selection.worldbookIds,
        draft.id,
      ]),
      NyxResourceKind.regex => selection.withIds(ResourceKind.regex, [
        ...selection.regexRuleIds,
        draft.id,
      ]),
    };
    await _commitSession(
      access,
      bound.withBodies(bodies),
      expectedRevision: expectedSessionRevision,
    );
    return _document(
      bodies.resources(draft.kind).firstWhere((item) => item.id == draft.id),
      kind,
      scope,
      bodies.revision,
    );
  }

  @override
  Future<NyxPluginResourceDocument> updateResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
    void Function(int committedSessionRevision)? onCommitted,
  }) async {
    checkCurrent(access);
    final opened = await _opened(
      access,
      kind,
      id,
      scope,
      expectedRevision,
      expectedCatalogRevision,
    );
    checkCurrent(access);
    final expectedSessionRevision = model.currentSession!.revision;
    final candidate = NyxPluginResourceMapper.patch(
      kind,
      opened.resource,
      content,
    );
    ResourceCatalogMapper.validateResource(candidate);
    if (scope == NyxResourceScope.global) {
      final catalog = await _repository.updateGuarded(
        candidate,
        expectedRevision: expectedCatalogRevision,
        checkCurrent: () => checkCurrent(access),
      );
      checkCurrent(access);
      return _document(
        catalog.resources(candidate.kind).firstWhere((item) => item.id == id),
        kind,
        scope,
        catalog.revision,
      );
    }
    final bodies = _bodies(opened.catalog, candidate);
    await _commitSession(
      access,
      model.currentSession!.resources.withBodies(bodies),
      expectedRevision: expectedSessionRevision,
      onCommitted: onCommitted,
    );
    return _document(
      bodies.resources(candidate.kind).firstWhere((item) => item.id == id),
      kind,
      scope,
      bodies.revision,
    );
  }

  @override
  Future<void> deleteResourceDocument(
    NyxPluginAccess access,
    NyxResourceKind kind,
    String id,
    NyxResourceScope scope, {
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    final opened = await _opened(
      access,
      kind,
      id,
      scope,
      expectedRevision,
      expectedCatalogRevision,
    );
    checkCurrent(access);
    final expectedSessionRevision = model.currentSession!.revision;
    if (scope == NyxResourceScope.global) {
      await _repository.deleteGuarded(
        opened.resource,
        expectedRevision: expectedCatalogRevision,
        checkCurrent: () => checkCurrent(access),
      );
      checkCurrent(access);
      return;
    }
    var selection = model.currentSession!.resources;
    switch (kind) {
      case NyxResourceKind.preset:
        final selectedId = switch (selection.presetMode) {
          ChatPresetMode.inherit => opened.catalog.defaultPresetId,
          ChatPresetMode.selected => selection.presetId,
          ChatPresetMode.none => null,
        };
        if (selectedId == id) {
          selection = selection.withPreset(ChatPresetMode.none);
        }
      case NyxResourceKind.worldbook:
        selection = selection.withIds(
          ResourceKind.worldbook,
          selection.worldbookIds.where((value) => value != id),
        );
        if (selection.characterWorldbookId == id) {
          selection = selection.withCharacterWorldbook(null);
        }
      case NyxResourceKind.regex:
        selection = selection.withIds(
          ResourceKind.regex,
          selection.regexRuleIds.where((value) => value != id),
        );
    }
    final bodies = _bodies(opened.catalog, opened.resource, delete: true);
    await _commitSession(
      access,
      selection.withBodies(
        bodies,
        hiddenResourceIds: {...selection.hiddenResourceIds, id},
      ),
      expectedRevision: expectedSessionRevision,
    );
  }

  @override
  Future<Map<String, Object?>> replaceResourceCollection(
    NyxPluginAccess access,
    NyxResourceKind kind,
    List<Map<String, Object?>> items,
    NyxResourceScope scope, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    if (kind != NyxResourceKind.regex || scope != NyxResourceScope.global) {
      throw const ResourceCatalogException(ResourceCatalogIssue.unsupported);
    }
    _bindingRevision(expectedCatalogRevision);
    if (items.length > NyxPluginResourceCollectionPorts.maxItems) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final rules = <RegexRule>[
      for (final item in items)
        NyxPluginResourceMapper.decode(kind, item) as RegexRule,
    ];
    final saved = await _repository.replaceGlobalRegexCollectionGuarded(
      rules,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () => checkCurrent(access),
    );
    checkCurrent(access);
    final committed = {for (final rule in saved.regexRules) rule.id: rule};
    // 回执仅返回稳定身份与真实修订，避免完整正文使成功提交超出回复传输配额。
    return {
      'kind': kind.name,
      'scope': scope.name,
      'catalogRevision': saved.revision,
      'items': [
        for (final rule in rules)
          if (committed[rule.id] case final savedRule?)
            {'id': rule.id, 'revision': savedRule.revision},
      ],
    };
  }

  @override
  Future<NyxPluginResourceDocument?> readCurrentPreset(
    NyxPluginAccess access,
  ) async {
    final query = _queryRepository;
    if (query != null) {
      checkCurrent(access);
      final session = model.currentSession!;
      final selection = session.resources;
      final characterId = session.promptCharacter.id;
      final id = switch (selection.presetMode) {
        ChatPresetMode.none => null,
        ChatPresetMode.selected => selection.presetId,
        ChatPresetMode.inherit => (await _loadMeta(
          access,
          NyxResourceScope.session,
        )).defaultPresetId,
      };
      if (id == null || selection.hiddenResourceIds.contains(id)) return null;
      Preset? resource = selection.bodyOverrides?.presets
          .where((item) => item.id == id)
          .firstOrNull;
      if (resource == null) {
        final loaded = await query.loadItem(id);
        checkCurrent(access);
        if (!identical(model.currentSession, session) ||
            session.resources != selection) {
          throw StateError('stale');
        }
        if (loaded is! Preset) return null;
        resource = loaded;
      }
      final projected = await _projectSinglePreset(
        access,
        resource,
        characterId: characterId,
        session: session,
        selection: selection,
      );
      return _document(
        projected,
        NyxResourceKind.preset,
        NyxResourceScope.session,
        selection.bodyOverrides?.revision ?? 0,
      );
    }
    final catalog = await _catalog(access, NyxResourceScope.session);
    final selection = model.currentSession!.resources;
    final id = switch (selection.presetMode) {
      ChatPresetMode.none => null,
      ChatPresetMode.selected => selection.presetId,
      ChatPresetMode.inherit => catalog.defaultPresetId,
    };
    final resource = catalog.presets.where((item) => item.id == id).firstOrNull;
    return resource == null
        ? null
        : _document(
            resource,
            NyxResourceKind.preset,
            NyxResourceScope.session,
            _revision(catalog, NyxResourceScope.session),
          );
  }

  Map<String, Object?> _bindingDocuments(ResourceCatalogSnapshot catalog) =>
      _bindingDocumentsFromMap(catalog.characterWorldbookBindings);

  Map<String, Object?> _bindingDocumentsFromMap(
    Map<String, CharacterWorldbookBinding> bindings,
  ) => {
    for (final entry in bindings.entries)
      entry.key: {
        'primaryId': entry.value.primaryId,
        'additionalIds': List<String>.of(entry.value.additionalIds),
      },
  };

  void _bindingRevision(int revision) {
    if (revision < 0 || revision > ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
  }

  void _worldbookBindingIds(ResourceCatalogSnapshot catalog, List<String> ids) {
    if (ids.length > ResourceCatalogSnapshot.maxWorldbooksPerBinding) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final seen = <String>{};
    for (final id in ids) {
      if (!ResourceCatalogLimits.validId(id) ||
          !seen.add(id) ||
          !catalog.worldbooks.any((book) => book.id == id)) {
        throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
      }
    }
  }

  void _characterBindingOwner(String characterId) {
    if (!ResourceCatalogLimits.validId(characterId) ||
        !(characterExists?.call(characterId) ??
            (model.currentSession?.promptCharacter.id == characterId))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
  }

  /// Shared bindings are read directly from their owner, never session lists.
  Future<Map<String, Object?>> readResourceBindings(
    NyxPluginAccess access,
  ) async {
    if (_queryRepository != null) {
      final meta = await _loadMeta(access, NyxResourceScope.global);
      return {
        'catalogRevision': meta.revision,
        'defaultWorldbookIds': List<String>.of(meta.defaultWorldbookIds),
        'characterWorldbookBindings': _bindingDocumentsFromMap(
          meta.characterWorldbookBindings,
        ),
      };
    }
    final catalog = await _catalog(access, NyxResourceScope.global);
    return {
      'catalogRevision': catalog.revision,
      'defaultWorldbookIds': List<String>.of(catalog.defaultWorldbookIds),
      'characterWorldbookBindings': _bindingDocuments(catalog),
    };
  }

  Future<int> setGlobalResourceBindings(
    NyxPluginAccess access,
    List<String> ids, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    _bindingRevision(expectedCatalogRevision);
    final copied = List<String>.of(ids);
    final catalog = await _catalog(access, NyxResourceScope.global);
    if (catalog.revision != expectedCatalogRevision) _conflict();
    _worldbookBindingIds(catalog, copied);
    final saved = await _repository.setDefaultWorldbooksGuarded(
      copied,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () => checkCurrent(access),
    );
    checkCurrent(access);
    return saved.revision;
  }

  Future<int> setCharacterResourceBindings(
    NyxPluginAccess access,
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    _bindingRevision(expectedCatalogRevision);
    _characterBindingOwner(characterId);
    final copied = List<String>.of(additionalIds);
    final catalog = await _catalog(access, NyxResourceScope.global);
    if (catalog.revision != expectedCatalogRevision) _conflict();
    _characterBindingOwner(characterId);
    _worldbookBindingIds(catalog, [?primaryId, ...copied]);
    final saved = await _repository.setCharacterWorldbooksGuarded(
      characterId,
      primaryId,
      copied,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () {
        checkCurrent(access);
        _characterBindingOwner(characterId);
      },
    );
    checkCurrent(access);
    return saved.revision;
  }

  @override
  Future<Map<String, Object?>> readResourceSelection(
    NyxPluginAccess access,
  ) async {
    if (_queryRepository != null) {
      final shared = await _loadMeta(access, NyxResourceScope.global);
      final session = model.currentSession!;
      final selection = session.resources;
      final meta = _effectiveMeta(shared, selection);
      final binding = meta.worldbookBindingForCharacter(
        session.promptCharacter.id,
        legacyPrimaryId: selection.characterWorldbookId,
      );
      final prefix = selection.usesPresetRegex
          ? selection.presetRegexPrefix(meta.defaultPresetId)
          : null;
      final companionIds = prefix == null
          ? const <String>[]
          : [
              for (final item in meta.summaries)
                if (item.kind == ResourceKind.regex &&
                    item.id.startsWith(prefix) &&
                    !selection.hiddenResourceIds.contains(item.id))
                  item.id,
              for (final rule
                  in selection.bodyOverrides?.regexRules ?? const [])
                if (rule.scriptType == RegexScriptType.preset &&
                    rule.canExecute &&
                    rule.id.startsWith(prefix) &&
                    !selection.hiddenResourceIds.contains(rule.id))
                  rule.id,
            ];
      final ruleIds = <String>{...selection.regexRuleIds, ...companionIds};
      final loaded = ruleIds.isEmpty
          ? const <CatalogResource>[]
          : await _queryRepository!.loadItems(ruleIds);
      checkCurrent(access);
      if (!identical(model.currentSession, session) ||
          session.resources != selection) {
        throw StateError('stale');
      }
      final regexCatalog = selection.effectiveCatalog(
        ResourceCatalogSnapshot(
          defaultPresetId: meta.defaultPresetId,
          regexRules: loaded.whereType<RegexRule>().toList(growable: false),
        ),
      );
      final effectiveRegexIds = selection.effectiveRegexIds(regexCatalog);
      final hasCharacterRegex = effectiveRegexIds.any(
        (id) => characterRegexRuleIndex(session.promptCharacter.id, id) != null,
      );
      return {
        'sessionId': session.id,
        'sessionRevision': session.revision,
        'catalogRevision': shared.revision,
        'characterId': session.promptCharacter.id,
        'presetMode': selection.presetMode.name,
        'presetId': selection.presetId,
        'characterWorldbookId': binding.primaryId,
        'legacyCharacterWorldbookId': selection.characterWorldbookId,
        'characterAdditionalWorldbookIds': List<String>.of(
          binding.additionalIds,
        ),
        'defaultWorldbookIds': List<String>.of(meta.defaultWorldbookIds),
        'worldbookIds': List<String>.of(selection.worldbookIds),
        'regexRuleIds': List<String>.of(effectiveRegexIds),
        'followPresetRegex': selection.followPresetRegex,
        'characterRegexEnabled': hasCharacterRegex,
        'quickPhraseIds': List<String>.of(selection.quickPhraseIds),
      };
    }
    final shared = await _catalog(access, NyxResourceScope.global);
    final session = model.currentSession!;
    final selection = session.resources;
    final catalog = selection.effectiveCatalog(shared);
    final binding = catalog.worldbookBindingForCharacter(
      session.promptCharacter.id,
      legacyPrimaryId: selection.characterWorldbookId,
    );
    final effectiveRegexIds = selection.effectiveRegexIds(catalog);
    final hasCharacterRegex = effectiveRegexIds.any(
      (id) => characterRegexRuleIndex(session.promptCharacter.id, id) != null,
    );
    return {
      'sessionId': session.id,
      'sessionRevision': session.revision,
      'catalogRevision': shared.revision,
      'characterId': session.promptCharacter.id,
      'presetMode': selection.presetMode.name,
      'presetId': selection.presetId,
      'characterWorldbookId': binding.primaryId,
      'legacyCharacterWorldbookId': selection.characterWorldbookId,
      'characterAdditionalWorldbookIds': List<String>.of(binding.additionalIds),
      'defaultWorldbookIds': List<String>.of(catalog.defaultWorldbookIds),
      'worldbookIds': List<String>.of(selection.worldbookIds),
      'regexRuleIds': List<String>.of(effectiveRegexIds),
      'followPresetRegex': selection.followPresetRegex,
      'characterRegexEnabled': hasCharacterRegex,
      'quickPhraseIds': List<String>.of(selection.quickPhraseIds),
    };
  }

  @override
  Future<void> updateResourceSelection(
    NyxPluginAccess access,
    Map<String, Object?> overrides, {
    required int expectedSessionRevision,
  }) async {
    checkCurrent(access);
    const fields = {
      'presetMode',
      'presetId',
      'worldbookIds',
      'characterWorldbookId',
      'regexRuleIds',
      'followPresetRegex',
      'quickPhraseIds',
      'bodyOverrides',
      'hiddenResourceIds',
    };
    if (overrides.keys.any((key) => !fields.contains(key))) {
      throw ArgumentError('不支持的会话资源选择字段');
    }
    final session = model.currentSession!;
    if (session.revision != expectedSessionRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final previous = session.resources;
    var selection = previous;
    List<String> ids(Object? value) {
      if (value is! List || value.any((item) => item is! String)) {
        throw ArgumentError('资源 ID 列表无效');
      }
      return value.cast<String>();
    }

    if (overrides.containsKey('presetMode') ||
        overrides.containsKey('presetId')) {
      final rawMode = overrides['presetMode'] ?? 'selected';
      if (rawMode is! String ||
          !const {'inherit', 'none', 'selected'}.contains(rawMode)) {
        throw ArgumentError('Preset 模式无效');
      }
      final rawId = overrides.containsKey('presetId')
          ? overrides['presetId']
          : previous.presetId;
      if (rawId != null && rawId is! String) {
        throw ArgumentError('Preset ID 无效');
      }
      final mode = switch (rawMode) {
        'inherit' => ChatPresetMode.inherit,
        'none' => ChatPresetMode.none,
        _ => ChatPresetMode.selected,
      };
      if ((mode == ChatPresetMode.selected) != (rawId != null)) {
        throw ArgumentError('Preset 选择不完整');
      }
      selection = selection.withPreset(mode, rawId as String?);
    }
    if (overrides.containsKey('followPresetRegex')) {
      final enabled = overrides['followPresetRegex'];
      if (enabled is! bool) throw ArgumentError('Preset regex flag invalid');
      selection = selection.withPresetRegex(enabled);
    }
    if (overrides.containsKey('worldbookIds')) {
      selection = selection.withIds(
        ResourceKind.worldbook,
        ids(overrides['worldbookIds']),
      );
    }
    if (overrides.containsKey('characterWorldbookId')) {
      final id = overrides['characterWorldbookId'];
      if (id != null && id is! String) throw ArgumentError('Worldbook ID 无效');
      selection = selection.withCharacterWorldbook(id as String?);
    }
    if (overrides.containsKey('regexRuleIds')) {
      selection = selection.withIds(
        ResourceKind.regex,
        ids(overrides['regexRuleIds']),
      );
    }
    if (overrides.containsKey('quickPhraseIds')) {
      selection = selection.withIds(
        ResourceKind.quickPhrase,
        ids(overrides['quickPhraseIds']),
      );
    }
    if (overrides.containsKey('bodyOverrides')) {
      final raw = overrides['bodyOverrides'];
      if (raw == null) {
        selection = selection.withBodies(
          ResourceCatalogSnapshot(),
          hiddenResourceIds: overrides.containsKey('hiddenResourceIds')
              ? ids(overrides['hiddenResourceIds'])
              : previous.hiddenResourceIds,
        );
      } else if (raw is Map<String, Object?>) {
        final revision = raw['revision'];
        if (revision is! int || revision < 0) {
          throw ArgumentError('资源正文修订无效');
        }
        List<CatalogResource> decodeList(String key, NyxResourceKind kind) {
          final values = raw[key] ?? const <Object?>[];
          if (values is! List) throw ArgumentError('资源正文无效');
          return [
            for (final value in values)
              if (value is Map<String, Object?>)
                NyxPluginResourceMapper.decode(kind, value)
              else
                throw ArgumentError('资源正文无效'),
          ];
        }

        final hidden = overrides.containsKey('hiddenResourceIds')
            ? ids(overrides['hiddenResourceIds'])
            : previous.hiddenResourceIds;
        selection = selection.withBodies(
          ResourceCatalogSnapshot(
            revision: revision,
            presets: decodeList(
              'presets',
              NyxResourceKind.preset,
            ).whereType<Preset>().toList(),
            worldbooks: decodeList(
              'worldbooks',
              NyxResourceKind.worldbook,
            ).whereType<Worldbook>().toList(),
            regexRules: decodeList(
              'regexRules',
              NyxResourceKind.regex,
            ).whereType<RegexRule>().toList(),
          ),
          hiddenResourceIds: hidden,
        );
      } else {
        throw ArgumentError('资源正文无效');
      }
    } else if (overrides.containsKey('hiddenResourceIds')) {
      selection = selection.withBodies(
        selection.bodyOverrides ?? ResourceCatalogSnapshot(),
        hiddenResourceIds: ids(overrides['hiddenResourceIds']),
      );
    }
    final bodies = selection.bodyOverrides;
    if (bodies != null) ResourceCatalogMapper.validate(bodies);
    final catalog = await _repository.loadForCharacter(
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    checkCurrent(access);
    final candidateCatalog = selection.effectiveCatalog(catalog);
    bool contains(ResourceKind kind, Iterable<String> selected) =>
        selected.every(
          (id) => candidateCatalog.resources(kind).any((item) => item.id == id),
        );
    if (!contains(ResourceKind.worldbook, selection.worldbookIds) ||
        !contains(ResourceKind.regex, selection.regexRuleIds) ||
        !contains(ResourceKind.quickPhrase, selection.quickPhraseIds) ||
        (selection.characterWorldbookId != null &&
            !candidateCatalog.worldbooks.any(
              (item) => item.id == selection.characterWorldbookId,
            )) ||
        (selection.presetId != null &&
            !candidateCatalog.presets.any(
              (item) => item.id == selection.presetId,
            ))) {
      throw StateError('会话资源选择引用了不可用的资源');
    }
    final token = model.captureSettings();
    if (token == null) throw StateError('stale');
    await _commitSession(
      access,
      selection,
      expectedRevision: expectedSessionRevision,
    );
  }

  @override
  Future<int> setDefaultPreset(
    NyxPluginAccess access,
    String? id, {
    required int expectedCatalogRevision,
  }) async {
    checkCurrent(access);
    final catalog = await _repository.load();
    checkCurrent(access);
    if (catalog.revision != expectedCatalogRevision ||
        (id != null && !catalog.presets.any((item) => item.id == id))) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    final saved = await _repository.setDefaultPresetGuarded(
      id,
      expectedRevision: expectedCatalogRevision,
      checkCurrent: () => checkCurrent(access),
    );
    checkCurrent(access);
    return saved.revision;
  }

  @override
  Future<Map<String, Object?>?> readCurrentPersona(
    NyxPluginAccess access,
  ) async {
    checkCurrent(access);
    await model.refreshPersonas();
    checkCurrent(access);
    if (model.personasUnavailable) throw StateError('无法读取人设目录');
    final value = model.persona;
    if (value == null) return null;
    return {
      'id': value.id,
      'name': value.name,
      'description': value.description,
      'placement': value.placement.name,
      'depth': value.depth,
      'role': value.role.name,
      'avatarId': value.avatarId,
      'avatarPath': value.avatarId == null
          ? null
          : 'nyx-asset://personas/${value.avatarId}',
      'title': value.title,
      'lorebook': value.lorebook,
      'connections': [
        for (final item in value.connections)
          {'type': item['type'], 'id': item['id']},
      ],
      'inherited': model.currentSession!.personaId == null,
      'scope': 'session',
    };
  }

  @override
  Future<Map<String, Object?>> readCurrentCharacter(
    NyxPluginAccess access,
  ) async {
    checkCurrent(access);
    final session = model.currentSession!;
    final value = session.promptCharacter;
    final own = value.id == session.character.id;
    final overrides = session.characterOverrides;
    final depth = value.depthPrompt;
    return {
      'scope': 'session',
      'sessionId': session.id,
      'sessionRevision': session.revision,
      'id': value.id,
      'name': value.name,
      'avatarPath': value.portraitPath == null
          ? null
          : 'nyx-asset://characters/${value.id}/portrait.png',
      'description': own
          ? overrides.description ?? value.description
          : value.description,
      'personality': own
          ? overrides.personality ?? value.personality
          : value.personality,
      'scenario': own ? overrides.scenario ?? value.scenario : value.scenario,
      'first_mes': own ? session.opening : value.openingMessage,
      'alternate_greetings': List<String>.of(value.alternateGreetings),
      'system_prompt': value.systemPrompt,
      'post_history_instructions': value.postHistoryInstructions,
      'mes_example': value.messageExample,
      'creator_notes': value.creatorNotes,
      'tags': List<String>.of(value.tags),
      'creator': value.creator,
      'character_version': value.characterVersion,
      'depth_prompt': depth == null
          ? null
          : {
              'prompt': depth.prompt,
              'depth': depth.depth,
              'role': depth.role.name,
            },
      'overriddenFields': [
        if (own && overrides.description != null) 'description',
        if (own && overrides.personality != null) 'personality',
        if (own && overrides.scenario != null) 'scenario',
        if (own && session.opening != value.openingMessage) 'first_mes',
      ],
    };
  }

  @override
  Future<Map<String, Object?>?> readCurrentModel(NyxPluginAccess access) async {
    checkCurrent(access);
    final value = await model.loadNativePluginModelConfiguration();
    checkCurrent(access);
    return NyxPluginResourceMapper.model(
      value,
      inherited: model.currentSession!.modelTarget == null,
    );
  }
}
