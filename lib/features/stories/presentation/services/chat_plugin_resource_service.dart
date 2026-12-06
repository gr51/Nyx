// 将原生插件资源读写交给真实目录与会话 CAS 所有者，默认持久化隔离正文而非修改工坊。
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/plugins/data/services/nyx_plugin_resource_mapper.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import '../../domain/models/chat_resource_selection.dart';
import '../view_models/chat_view_model.dart';

final class ChatPluginResourceService
    implements NyxPluginResourceDocumentPorts, NyxPluginCharacterReadPorts {
  ChatPluginResourceService({required this.model, required this.checkCurrent});
  final ChatViewModel model;
  final void Function(NyxPluginAccess access) checkCurrent;

  ResourceCatalogRepository get _repository =>
      model.resources ?? (throw UnsupportedError('当前聊天未提供资源目录'));

  Future<ResourceCatalogSnapshot> _catalog(
    NyxPluginAccess access,
    NyxResourceScope scope,
  ) async {
    checkCurrent(access);
    final session = model.currentSession!;
    final selection = session.resources;
    final result = scope == NyxResourceScope.global
        ? await _repository.load()
        : await _repository.loadForCharacter(
            characterId: session.promptCharacter.id,
            presetId: selection.presetId,
            useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
          );
    checkCurrent(access);
    if (!identical(model.currentSession, session) ||
        (scope == NyxResourceScope.session && session.resources != selection)) {
      throw StateError('stale');
    }
    if (scope == NyxResourceScope.global) return result;
    final merged = selection.effectiveCatalog(result);
    final projected = await _repository.projectForCharacter(
      merged,
      characterId: session.promptCharacter.id,
      presetId: selection.presetId,
      useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
    );
    checkCurrent(access);
    // Overlay presets have already passed through the repository's owner.
    return projected;
  }

  int _revision(ResourceCatalogSnapshot catalog, NyxResourceScope scope) =>
      scope == NyxResourceScope.global
      ? catalog.revision
      : model.currentSession!.resources.bodyOverrides?.revision ?? 0;

  List<CatalogResource> _visible(
    ResourceCatalogSnapshot catalog,
    NyxResourceKind kind,
    NyxResourceScope scope,
  ) {
    final values = catalog.resources(NyxPluginResourceMapper.catalogKind(kind));
    if (scope == NyxResourceScope.global) return values;
    final selection = model.currentSession!.resources;
    final ids = switch (kind) {
      NyxResourceKind.worldbook => [
        ...selection.worldbookIds,
        ?selection.characterWorldbookId,
      ],
      NyxResourceKind.regex => selection.regexRuleIds,
      NyxResourceKind.preset => switch (selection.presetMode) {
        ChatPresetMode.none => const <String>[],
        ChatPresetMode.selected => [?selection.presetId],
        ChatPresetMode.inherit => [?catalog.defaultPresetId],
      },
    };
    return [
      for (final id in ids.toSet()) ...values.where((item) => item.id == id),
    ];
  }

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
    for (final resource in _visible(catalog, kind, scope))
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
    final catalog = await _catalog(access, scope);
    return {
      'scope': scope.name,
      'catalogRevision': _revision(catalog, scope),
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
    final catalog = await _catalog(access, scope);
    final resource = _visible(
      catalog,
      kind,
      scope,
    ).where((item) => item.id == id).firstOrNull;
    return resource == null
        ? null
        : _document(resource, kind, scope, _revision(catalog, scope));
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
    final resource = _visible(
      catalog,
      kind,
      scope,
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
    await _commitSession(access, bound.withBodies(bodies), expectedRevision: expectedSessionRevision);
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
  }) async {
    checkCurrent(access);
    final expectedSessionRevision = model.currentSession!.revision;
    final opened = await _opened(
      access,
      kind,
      id,
      scope,
      expectedRevision,
      expectedCatalogRevision,
    );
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
    final expectedSessionRevision = model.currentSession!.revision;
    final opened = await _opened(
      access,
      kind,
      id,
      scope,
      expectedRevision,
      expectedCatalogRevision,
    );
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
        selection = selection.withPreset(ChatPresetMode.none);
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
  Future<NyxPluginResourceDocument?> readCurrentPreset(
    NyxPluginAccess access,
  ) async {
    final catalog = await _catalog(access, NyxResourceScope.session);
    final resource = _visible(
      catalog,
      NyxResourceKind.preset,
      NyxResourceScope.session,
    ).firstOrNull;
    return resource == null
        ? null
        : _document(
            resource,
            NyxResourceKind.preset,
            NyxResourceScope.session,
            _revision(catalog, NyxResourceScope.session),
          );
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
