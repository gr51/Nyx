// 约定共享目录读写、修订冲突与变更通知的边界，不向调用方泄漏文档内容。
import 'dart:async';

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

final class ResourceCatalogException implements Exception {
  const ResourceCatalogException(this.issue);
  final ResourceCatalogIssue issue;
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
  /// Implementations without ST-aware data loading retain load().
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => load();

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
}
