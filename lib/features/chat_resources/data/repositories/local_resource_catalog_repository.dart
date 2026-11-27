// 串行管理共享目录 CRUD，以资源和目录修订检查避免旧草稿覆盖新数据。
import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../services/resource_catalog_file_store.dart';
import '../services/resource_catalog_mapper.dart';
import '../services/resource_catalog_append.dart';
import '../services/st_preset_context.dart';

final class LocalResourceCatalogRepository extends ResourceCatalogRepository {
  LocalResourceCatalogRepository({
    this._directoryProvider = getApplicationDocumentsDirectory,
    this._fileStore = const ResourceCatalogFileStore(),
  });

  final Future<Directory> Function() _directoryProvider;
  final ResourceCatalogFileStore _fileStore;
  static final _tails = <String, Future<void>>{};

  /// Call only after the shell has stopped catalog write scheduling.
  static Future<void> drainWrites() async {
    while (_tails.isNotEmpty) {
      await Future.wait(_tails.values.toList());
    }
  }

  /// Every instance in this isolate shares a canonical per-file queue. This
  /// process owns the catalog; cross-isolate/process writers are not supported.
  Future<T> _run<T>(
    Future<T> Function(Directory) action,
    ResourceCatalogIssue fallback,
  ) async {
    try {
      final directory = await _fileStore.documents(await _directoryProvider());
      final key = Platform.isWindows
          ? directory.path.toLowerCase()
          : directory.path;
      final previous = _tails[key];
      final release = Completer<void>();
      final turn = release.future;
      _tails[key] = turn;
      if (previous != null) await previous;
      try {
        return await action(directory);
      } finally {
        release.complete();
        if (identical(_tails[key], turn)) _tails.remove(key);
      }
    } on ResourceCatalogException {
      rethrow;
    } catch (_) {
      // Do not leak source text, file contents, paths or platform diagnostics.
      throw ResourceCatalogException(fallback);
    }
  }

  @override
  Future<ResourceCatalogSnapshot> load() => _load();

  @override
  Future<ResourceCatalogSnapshot> loadForCharacter({
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => _load(
    projectStPreset: true,
    characterId: characterId,
    presetId: presetId,
    useDefaultPreset: useDefaultPreset,
    generationMode: generationMode,
  );

  Future<ResourceCatalogSnapshot> _load({
    bool projectStPreset = false,
    String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => _run((directory) async {
        final bytes = await _fileStore.read(directory);
        final snapshot = bytes == null
            ? ResourceCatalogSnapshot()
            : ResourceCatalogMapper.decode(bytes);
        if (!projectStPreset) return snapshot;
        final targetPresetId = useDefaultPreset
            ? snapshot.defaultPresetId
            : presetId;
        if (targetPresetId == null) return snapshot;
        return ResourceCatalogSnapshot(
          revision: snapshot.revision,
          defaultPresetId: snapshot.defaultPresetId,
          presets: [
            for (final preset in snapshot.presets)
              if (targetPresetId == preset.id)
                selectStPresetCharacter(
                  preset,
                  characterId: characterId,
                  generationMode: generationMode,
                )
              else
                preset,
          ],
          worldbooks: snapshot.worldbooks,
          regexRules: snapshot.regexRules,
          quickPhrases: snapshot.quickPhrases,
        );
      }, ResourceCatalogIssue.load);

  Future<ResourceCatalogSnapshot> _edit(
    ResourceCatalogSnapshot Function(ResourceCatalogSnapshot) transform,
  ) async {
    final changed = await _run((directory) async {
      final before = await _fileStore.read(directory);
      final current = before == null
          ? ResourceCatalogSnapshot()
          : ResourceCatalogMapper.decode(before);
      if (current.revision >= ResourceCatalogLimits.revision) {
        throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
      }
      final next = transform(current);
      final bytes = ResourceCatalogMapper.encode(next);
      await _fileStore.publish(directory, before, bytes);
      return next;
    }, ResourceCatalogIssue.save);
    notifyChanged();
    return changed;
  }

  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) =>
      _edit((current) {
        ResourceCatalogMapper.validateResource(resource);
        if (resource.revision != 0) {
          throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
        }
        final values = _all(current);
        if (values.any((r) => r.id == resource.id)) _conflict();
        values.add(resource.withRevision(current.revision + 1));
        return _snapshot(current, values, current.defaultPresetId);
      });

  @override
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) {
    final frozen = List<CatalogResource>.unmodifiable(drafts);
    return _edit(
      (current) => prepareCatalogAppend(
        current,
        frozen,
        expectedRevision: expectedRevision,
      ),
    );
  }

  @override
  Future<ResourceCatalogSnapshot> update(CatalogResource resource) =>
      _edit((current) {
        ResourceCatalogMapper.validateResource(resource);
        final values = _all(current);
        final index = _index(values, resource);
        values[index] = resource.withRevision(current.revision + 1);
        return _snapshot(current, values, current.defaultPresetId);
      });

  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) => _edit((
    current,
  ) {
    final values = _all(current);
    values.removeAt(_index(values, resource));
    return _snapshot(
      current,
      values,
      current.defaultPresetId == resource.id ? null : current.defaultPresetId,
    );
  });

  @override
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  }) => _edit((current) {
    if (current.revision != expectedRevision) _conflict();
    if (id != null && !current.presets.any((p) => p.id == id)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    return _snapshot(current, _all(current), id);
  });

  int _index(List<CatalogResource> values, CatalogResource resource) {
    final index = values.indexWhere(
      (r) => r.id == resource.id && r.kind == resource.kind,
    );
    if (index < 0 || values[index].revision != resource.revision) _conflict();
    return index;
  }

  List<CatalogResource> _all(ResourceCatalogSnapshot s) => [
    ...s.presets,
    ...s.worldbooks,
    ...s.regexRules,
    ...s.quickPhrases,
  ];
  ResourceCatalogSnapshot _snapshot(
    ResourceCatalogSnapshot before,
    List<CatalogResource> values,
    String? defaultId,
  ) => ResourceCatalogSnapshot(
    revision: before.revision + 1,
    defaultPresetId: defaultId,
    presets: values.whereType<Preset>().toList(),
    worldbooks: values.whereType<Worldbook>().toList(),
    regexRules: values.whereType<RegexRule>().toList(),
    quickPhrases: values.whereType<QuickPhrase>().toList(),
  );
  Never _conflict() =>
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
}
