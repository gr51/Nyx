// 串行管理共享目录 CRUD，以资源和目录修订检查避免旧草稿覆盖新数据。
import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';

import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../services/resource_catalog_file_store.dart';
import '../services/resource_catalog_work.dart';
import '../services/preset_mapper.dart';
import '../services/regex_rule_mapper.dart';
import '../services/worldbook_mapper.dart';

final class LocalResourceCatalogRepository extends ResourceCatalogRepository {
  LocalResourceCatalogRepository({
    this._directoryProvider = getApplicationDocumentsDirectory,
    this._fileStore = const ResourceCatalogFileStore(),
    this.trashRepository,
  });

  final Future<Directory> Function() _directoryProvider;
  final ResourceCatalogFileStore _fileStore;
  final TrashRepository? trashRepository;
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
    return loadResourceCatalog(
      bytes,
      projectStPreset: projectStPreset,
      characterId: characterId,
      presetId: presetId,
      useDefaultPreset: useDefaultPreset,
      generationMode: generationMode,
    );
  }, ResourceCatalogIssue.load);

  Future<ResourceCatalogSnapshot> _edit(
    ResourceCatalogEdit edit, {
    Future<void> Function(ResourceCatalogSnapshot)? beforePublish,
  }) async {
    final changed = await _run((directory) async {
      final before = await _fileStore.read(directory);
      final result = await editResourceCatalog(before, edit);
      await beforePublish?.call(result.current);
      await _fileStore.publish(directory, before, result.bytes);
      return result.next;
    }, ResourceCatalogIssue.save);
    notifyChanged();
    return changed;
  }

  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) => _edit(
    ResourceCatalogEdit(ResourceCatalogEditKind.create, resource: resource),
  );

  @override
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) {
    return _edit(
      ResourceCatalogEdit(
        ResourceCatalogEditKind.append,
        drafts: drafts,
        expectedRevision: expectedRevision,
      ),
    );
  }

  @override
  Future<ResourceCatalogSnapshot> update(CatalogResource resource) => _edit(
    ResourceCatalogEdit(ResourceCatalogEditKind.update, resource: resource),
  );

  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) => _edit(
    ResourceCatalogEdit(ResourceCatalogEditKind.delete, resource: resource),
    beforePublish: (current) async {
      final trash = trashRepository;
      if (trash == null) return;
      // 使用锁内的原始资源，避免调用方的编辑投影或同修订草稿污染快照。
      final values = _all(current);
      final stored = values[_index(values, resource)];
      final snapshot = await _encodeDeletionSnapshot(stored);
      if (snapshot == null) return;
      await trash.moveToTrash(
        TrashItem.forDeletion(
          category: snapshot.$1,
          originalId: stored.id,
          title: stored.name,
          payload: snapshot.$2,
        ),
      );
    },
  );

  @override
  Future<ResourceCatalogSnapshot> setDefaultPreset(
    String? id, {
    required int expectedRevision,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.setDefault,
      presetId: id,
      expectedRevision: expectedRevision,
    ),
  );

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
  Never _conflict() =>
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
}

// Keep this closure outside the repository scope, just like catalog work.
Future<(TrashItemCategory, Map<String, Object?>)?> _encodeDeletionSnapshot(
  CatalogResource stored,
) => runResourceCatalogWork(
  ResourceCatalogEdit(
    ResourceCatalogEditKind.delete,
    resource: stored,
  ).inputSize,
  () => switch (stored) {
    Worldbook() => (
      TrashItemCategory.worldbook,
      WorldbookMapper.encode(stored),
    ),
    Preset() => (TrashItemCategory.preset, PresetMapper.encode(stored)),
    RegexRule() => (TrashItemCategory.regex, RegexRuleMapper.encode(stored)),
    // 快捷短语没有回收站分类，保留既有永久删除语义。
    QuickPhrase() => null,
  },
);
