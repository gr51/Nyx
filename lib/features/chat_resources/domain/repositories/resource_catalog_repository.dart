// 约定共享目录读写、修订冲突与变更通知的边界，不向调用方泄漏文档内容。
import 'dart:async';

import 'package:nyx/domain/models/plugin_rpc_error.dart';

import '../models/prompt_generation_mode.dart';
import '../models/resource_catalog_snapshot.dart';

enum ResourceCatalogIssue {
  load,
  save,
  corrupt,
  unsupported,
  invalid,
  tooLarge,
  conflict,
}

final class ResourceCatalogException implements PluginRpcError {
  const ResourceCatalogException(this.issue);
  final ResourceCatalogIssue issue;

  @override
  String get pluginRpcErrorCode => switch (issue) {
    ResourceCatalogIssue.conflict => 'resource_conflict',
    ResourceCatalogIssue.invalid => 'invalid_arguments',
    ResourceCatalogIssue.tooLarge => 'response_too_large',
    ResourceCatalogIssue.unsupported => 'unsupported',
    ResourceCatalogIssue.corrupt => 'invalid_state',
    ResourceCatalogIssue.load ||
    ResourceCatalogIssue.save => 'operation_failed',
  };
}

typedef ResourceItemSummary = ({
  String id,
  ResourceKind kind,
  String name,
  int revision,
  int position,
});

/// Lightweight catalog metadata and item summaries without item JSON payloads.
final class ResourceCatalogMeta {
  ResourceCatalogMeta({
    this.revision = 0,
    this.defaultPresetId,
    List<String> defaultWorldbookIds = const [],
    Map<String, CharacterWorldbookBinding> characterWorldbookBindings =
        const {},
    List<ResourceItemSummary> summaries = const [],
  }) : defaultWorldbookIds = List.unmodifiable(defaultWorldbookIds),
       characterWorldbookBindings = Map.unmodifiable(
         characterWorldbookBindings,
       ),
       summaries = List.unmodifiable(summaries);

  factory ResourceCatalogMeta.fromSnapshot(ResourceCatalogSnapshot snapshot) {
    final summaries = <ResourceItemSummary>[];
    for (final kind in ResourceKind.values) {
      final list = snapshot.resources(kind);
      for (var i = 0; i < list.length; i++) {
        final item = list[i];
        summaries.add((
          id: item.id,
          kind: item.kind,
          name: item.name,
          revision: item.revision,
          position: i,
        ));
      }
    }
    return ResourceCatalogMeta(
      revision: snapshot.revision,
      defaultPresetId: snapshot.defaultPresetId,
      defaultWorldbookIds: snapshot.defaultWorldbookIds,
      characterWorldbookBindings: snapshot.characterWorldbookBindings,
      summaries: summaries,
    );
  }

  final int revision;
  final String? defaultPresetId;
  final List<String> defaultWorldbookIds;
  final Map<String, CharacterWorldbookBinding> characterWorldbookBindings;
  final List<ResourceItemSummary> summaries;

  List<ResourceItemSummary> summariesFor(ResourceKind kind) => [
    for (final item in summaries)
      if (item.kind == kind) item,
  ];

  CharacterWorldbookBinding worldbookBindingForCharacter(
    String? characterId, {
    String? legacyPrimaryId,
  }) =>
      characterWorldbookBindings[characterId] ??
      CharacterWorldbookBinding(primaryId: legacyPrimaryId);
}

/// Optional lightweight read interface implemented by SQLite-backed
/// repositories so callers can query metadata or specific resources without
/// hydrating the full catalog snapshot.
abstract interface class ResourceCatalogQueryRepository {
  Future<ResourceCatalogMeta> loadMeta();

  Future<List<CatalogResource>> loadByKind(ResourceKind kind);

  Future<CatalogResource?> loadItem(String id);

  Future<List<CatalogResource>> loadItems(Iterable<String> ids);
}

abstract class ResourceCatalogRepository {
  final _changes = StreamController<void>.broadcast();

  /// Fires after every change made through this repository, for whoever
  /// shows something the catalog decides.
  Stream<void> get changes => _changes.stream;

  /// For implementations: a change went through.
  void notifyChanged() => _changes.add(null);

  Future<ResourceCatalogSnapshot> load();

  /// Loads a detached catalog view with only the selected ST preset projected
  /// for this character; null characterId explicitly selects shared order.
  /// The target is the catalog default when useDefaultPreset is true, otherwise
  /// exactly presetId. A null or missing target leaves every preset unchanged.
  /// A generation mode produces a request-only projection, never a catalog edit.
  /// Implementations without ST-aware loading retain load() data and attach
  /// the request-only character context used to resolve shared bindings.
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) async => (await load()).copyWith(projectedCharacterId: () => characterId);

  /// Projects a detached session-local snapshot through the same preset owner
  /// as [loadForCharacter]. It never reads or publishes the shared catalog.
  /// Implementations without preset projection fail explicitly instead of
  /// silently reusing another character's order or generation-mode prompts.
  Future<ResourceCatalogSnapshot> projectForCharacter(
    ResourceCatalogSnapshot snapshot, {
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  Future<ResourceCatalogSnapshot> read() => load();

  /// A fresh draft has a new opaque ID and revision zero. Always use the
  /// returned snapshot: the repository, not the editor, assigns revisions.
  Future<ResourceCatalogSnapshot> create(CatalogResource resource);

  /// Creates only after catalog CAS and the application-owned publication gate.
  Future<ResourceCatalogSnapshot> addGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Deletes the exact opened resource under the same final publication gate.
  Future<ResourceCatalogSnapshot> deleteGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Implementations must publish the entire batch once or leave it untouched.
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Publishes the entire batch under catalog CAS and a final synchronous gate.
  Future<ResourceCatalogSnapshot> appendGuarded(
    List<CatalogResource> drafts, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Replaces only global-source regex rules in the supplied order, in one
  /// catalog CAS and publication. Other regex sources and catalog defaults stay
  /// intact. Existing IDs carry their current revision; new IDs use zero.
  /// Unchanged bodies keep their revision; changed/new bodies receive the new
  /// catalog revision. Empty items explicitly clear the global-source subset.
  /// The final synchronous gate runs immediately before atomic publication.
  Future<ResourceCatalogSnapshot> replaceGlobalRegexCollectionGuarded(
    List<RegexRule> items, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Both operations compare the ID, kind and revision of the opened resource.
  /// Concurrent edits to unrelated resources need not invalidate this draft.
  Future<ResourceCatalogSnapshot> update(CatalogResource resource);

  /// Update one resource with an application-owned final publication gate.
  /// Implementations must call [checkCurrent] inside the same serialized write
  /// section immediately before publishing bytes, and must compare the catalog
  /// revision with [expectedRevision]. A failed gate leaves the catalog intact.
  Future<ResourceCatalogSnapshot> updateGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  Future<ResourceCatalogSnapshot> delete(CatalogResource resource);

  /// Compares the snapshot revision. Null explicitly clears the default.
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  });

  Future<ResourceCatalogSnapshot> setDefaultPresetGuarded(
    String? id, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Replaces ordered shared defaults under catalog CAS and a final gate.
  Future<ResourceCatalogSnapshot> setDefaultWorldbooksGuarded(
    List<String> ids, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// A null primary is an explicit character-owned clear, not legacy fallback.
  /// Character availability is checked by the caller; IDs and worldbook
  /// existence are validated again within the serialized catalog edit.
  Future<ResourceCatalogSnapshot> setCharacterWorldbooksGuarded(
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );

  /// Removes a deleted character's explicit worldbook binding entry under CAS.
  Future<ResourceCatalogSnapshot> clearCharacterWorldbooks(
    String characterId, {
    required int expectedRevision,
  }) => Future.error(
    const ResourceCatalogException(ResourceCatalogIssue.unsupported),
  );
}
