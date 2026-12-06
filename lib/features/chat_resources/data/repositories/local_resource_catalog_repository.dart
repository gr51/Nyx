// 串行管理共享目录 CRUD，以资源和目录修订检查避免旧草稿覆盖新数据。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
  static final _pending = <Future<void>>{};
  static final _cache = <String, _CatalogCacheEntry>{};

  /// Call only after the shell has stopped catalog write scheduling.
  static Future<void> drainWrites() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

  /// Replaced files may happen to share the old metadata used by cache lookups.
  static void invalidateAfterRestore() => _cache.clear();

  /// Every instance in this isolate shares a canonical per-file queue. This
  /// process owns the catalog; cross-isolate/process writers are not supported.
  Future<T> _run<T>(
    Future<T> Function(Directory) action,
    ResourceCatalogIssue fallback,
  ) async {
    final settled = Completer<void>();
    // Enroll before resolving the path; an accepted edit may not be queued yet.
    _pending.add(settled.future);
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
    } on _CatalogPublicationRejected catch (rejection) {
      // 保留调用方自己的拒绝原因，不把租约撤销误报为目录保存失败。
      Error.throwWithStackTrace(rejection.error, rejection.stackTrace);
    } on ResourceCatalogException {
      rethrow;
    } catch (_) {
      // Do not leak source text, file contents, paths or platform diagnostics.
      throw ResourceCatalogException(fallback);
    } finally {
      _pending.remove(settled.future);
      settled.complete();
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

  @override
  Future<ResourceCatalogSnapshot> projectForCharacter(
    ResourceCatalogSnapshot snapshot, {
    required String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => projectResourceCatalog(
    snapshot,
    characterId: characterId,
    presetId: presetId,
    useDefaultPreset: useDefaultPreset,
    generationMode: generationMode,
  );

  String _cacheKey(Directory directory) =>
      Platform.isWindows ? directory.path.toLowerCase() : directory.path;

  Future<ResourceCatalogSnapshot> _load({
    bool projectStPreset = false,
    String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => _run((directory) async {
    final key = _cacheKey(directory);
    final stat = await _fileStore.stat(directory);
    final cached = _cache[key];
    ResourceCatalogSnapshot base;
    if (cached != null &&
        cached.length == stat?.length &&
        cached.modifiedMicros == stat?.modifiedMicros) {
      base = cached.snapshot;
    } else {
      final bytes = await _fileStore.read(directory);
      base = await loadResourceCatalog(bytes);
      _cache[key] = _CatalogCacheEntry(
        length: stat?.length,
        modifiedMicros: stat?.modifiedMicros,
        bytes: bytes,
        snapshot: base,
      );
    }
    if (!projectStPreset) return base;
    return projectResourceCatalog(
      base,
      characterId: characterId,
      presetId: presetId,
      useDefaultPreset: useDefaultPreset,
      generationMode: generationMode,
    );
  }, ResourceCatalogIssue.load);

  Future<ResourceCatalogSnapshot> _edit(
    ResourceCatalogEdit edit, {
    Future<void> Function(ResourceCatalogSnapshot)? beforePublish,
    void Function()? publicationGate,
  }) async {
    final changed = await _run((directory) async {
      final key = _cacheKey(directory);
      final beforeStat = await _fileStore.stat(directory);
      final cached = _cache[key];
      _cache.remove(key);
      final before = await _fileStore.read(directory);
      final cacheMatches =
          cached != null &&
          cached.length == beforeStat?.length &&
          cached.modifiedMicros == beforeStat?.modifiedMicros &&
          resourceCatalogBytesEqual(cached.bytes, before);
      final result = await editResourceCatalog(
        before,
        edit,
        cachedCurrent: cacheMatches ? cached.snapshot : null,
      );
      await beforePublish?.call(result.current);
      ResourceCatalogFileStat? committedStat;
      if (publicationGate == null) {
        await _fileStore.publish(directory, before, result.bytes);
        try {
          committedStat = await _fileStore.stat(directory);
        } catch (_) {
          // 已经成功替换；缓存刷新失败不能把提交报成失败。
        }
      } else {
        committedStat = await _fileStore.publishGuarded(
          directory,
          before,
          result.bytes,
          checkCurrent: publicationGate,
        );
      }
      if (committedStat != null) {
        _cache[key] = _CatalogCacheEntry(
          length: committedStat.length,
          modifiedMicros: committedStat.modifiedMicros,
          bytes: result.bytes,
          snapshot: result.next,
        );
      }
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
  Future<ResourceCatalogSnapshot> updateGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.update,
      resource: resource,
      expectedRevision: expectedRevision,
    ),
    publicationGate: () {
      try {
        checkCurrent();
      } catch (error, stackTrace) {
        throw _CatalogPublicationRejected(error, stackTrace);
      }
    },
  );

  @override
  Future<ResourceCatalogSnapshot> addGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.create,
      resource: resource,
      expectedRevision: expectedRevision,
    ),
    publicationGate: () {
      try {
        checkCurrent();
      } catch (error, stackTrace) {
        throw _CatalogPublicationRejected(error, stackTrace);
      }
    },
  );

  @override
  Future<ResourceCatalogSnapshot> deleteGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _delete(
    resource,
    expectedRevision: expectedRevision,
    publicationGate: () {
      try {
        checkCurrent();
      } catch (error, stackTrace) {
        throw _CatalogPublicationRejected(error, stackTrace);
      }
    },
  );

  @override
  Future<ResourceCatalogSnapshot> delete(CatalogResource resource) =>
      _delete(resource);

  Future<ResourceCatalogSnapshot> _delete(
    CatalogResource resource, {
    int? expectedRevision,
    void Function()? publicationGate,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.delete,
      resource: resource,
      expectedRevision: expectedRevision,
    ),
    publicationGate: publicationGate,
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

final class _CatalogPublicationRejected implements Exception {
  const _CatalogPublicationRejected(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

final class _CatalogCacheEntry {
  const _CatalogCacheEntry({
    required this.length,
    required this.modifiedMicros,
    required this.bytes,
    required this.snapshot,
  });
  final int? length;
  final int? modifiedMicros;
  final Uint8List? bytes;
  final ResourceCatalogSnapshot snapshot;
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
