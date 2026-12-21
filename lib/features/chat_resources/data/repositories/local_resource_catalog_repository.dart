// 串行管理共享目录 CRUD，以资源和目录修订检查避免旧草稿覆盖新数据。
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:nyx/domain/models/trash_item.dart';
import 'package:nyx/domain/repositories/trash_repository.dart';

import '../../domain/models/prompt_generation_mode.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../services/preset_mapper.dart';
import '../services/regex_rule_mapper.dart';
import '../services/resource_catalog_file_store.dart';
import '../services/resource_catalog_mapper.dart';
import '../services/resource_catalog_sqlite_store.dart';
import '../services/resource_catalog_work.dart';
import '../services/worldbook_mapper.dart';

final class LocalResourceCatalogRepository extends ResourceCatalogRepository
    implements ResourceCatalogQueryRepository {
  LocalResourceCatalogRepository({
    this._directoryProvider = getApplicationDocumentsDirectory,
    this._fileStore = const ResourceCatalogFileStore(),
    this.trashRepository,
  });

  final Future<Directory> Function() _directoryProvider;
  final ResourceCatalogFileStore _fileStore;
  final TrashRepository? trashRepository;
  late final ResourceCatalogSqliteStore _sqliteStore =
      ResourceCatalogSqliteStore(fileStore: _fileStore);

  static final _tails = <String, Future<void>>{};
  static final _pending = <Future<void>>{};
  static final _cache = <String, ResourceCatalogSnapshot>{};

  // 单条查询不加载整个目录。跨会话仅复用最近一次校验过的共享世界书。
  static ({String key, int revision, Worldbook book})? _lastWorldbook;
  static int _restoreGeneration = 0;

  /// Call only after the shell has stopped catalog write scheduling.
  static Future<void> drainWrites() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
    await ResourceCatalogSqliteStore.closeAll();
  }

  /// Replaced files may happen to share the old metadata used by cache lookups.
  static void invalidateAfterRestore() {
    _restoreGeneration++;
    _lastWorldbook = null;
    _cache.clear();
    ResourceCatalogSqliteStore.scheduleCloseAll();
  }

  /// Every instance in this isolate shares a canonical per-directory queue.
  /// This process owns the catalog; cross-isolate/process writers are not
  /// supported.
  Future<T> _run<T>(
    Future<T> Function(Directory) action,
    ResourceCatalogIssue fallback,
  ) async {
    final settled = Completer<void>();
    // Enroll before resolving the path; an accepted edit may not be queued yet.
    _pending.add(settled.future);
    try {
      final directory = await _fileStore.documents(await _directoryProvider());
      final key = _cacheKey(directory);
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

  Future<ResourceCatalogSnapshot?> _cachedIfFresh(Directory directory) async {
    final cached = _cache[_cacheKey(directory)];
    if (cached == null) return null;
    final dbRevision = await _sqliteStore.readRevision(directory);
    return dbRevision == cached.revision ? cached : null;
  }

  @override
  Future<ResourceCatalogMeta> loadMeta() => _run((directory) async {
    final cached = await _cachedIfFresh(directory);
    if (cached != null) return ResourceCatalogMeta.fromSnapshot(cached);
    return _sqliteStore.loadMeta(directory);
  }, ResourceCatalogIssue.load);

  @override
  Future<List<CatalogResource>> loadByKind(ResourceKind kind) =>
      _run((directory) async {
        final cached = await _cachedIfFresh(directory);
        if (cached != null) {
          return List<CatalogResource>.of(cached.resources(kind));
        }
        return _sqliteStore.loadByKind(directory, kind);
      }, ResourceCatalogIssue.load);

  @override
  Future<CatalogResource?> loadItem(String id) => _run((directory) async {
    final cached = await _cachedIfFresh(directory);
    if (cached != null) {
      for (final kind in ResourceKind.values) {
        for (final item in cached.resources(kind)) {
          if (item.id == id) return item;
        }
      }
      return null;
    }
    final key = _cacheKey(directory);
    final generation = _restoreGeneration;
    final last = _lastWorldbook;
    if (last != null && last.key == key && last.book.id == id) {
      final revision = await _sqliteStore.readRevision(directory);
      if (generation == _restoreGeneration && revision == last.revision) {
        return last.book;
      }
      if (identical(_lastWorldbook?.book, last.book)) _lastWorldbook = null;
    }

    // _run 串行化同目录读写；迁移完成后再记录实际修订号。
    final item = await _sqliteStore.readItem(directory, id);
    if (item is Worldbook && item.id == id) {
      final revision = await _sqliteStore.readRevision(directory);
      if (generation == _restoreGeneration && revision != null && revision > 0) {
        _lastWorldbook = (key: key, revision: revision, book: item);
      }
    }
    return item;
  }, ResourceCatalogIssue.load);

  @override
  Future<List<CatalogResource>> loadItems(Iterable<String> ids) {
    final requested = List<String>.unmodifiable(ids);
    return _run((directory) async {
      if (requested.isEmpty) return const [];
      final cached = await _cachedIfFresh(directory);
      if (cached != null) {
        final byId = <String, CatalogResource>{
          for (final kind in ResourceKind.values)
            for (final item in cached.resources(kind)) item.id: item,
        };
        final seen = <String>{};
        return [
          for (final id in requested)
            if (seen.add(id)) ?byId[id],
        ];
      }
      return _sqliteStore.readItems(directory, requested);
    }, ResourceCatalogIssue.load);
  }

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

  Future<ResourceCatalogSnapshot> _loadCurrent(Directory directory) async {
    final key = _cacheKey(directory);
    final cached = _cache[key];
    if (cached != null) {
      final dbRevision = await _sqliteStore.readRevision(directory);
      if (dbRevision == cached.revision) {
        return cached;
      }
    }
    final loaded = await _sqliteStore.loadSnapshot(directory);
    if (_lastWorldbook?.key == key) _lastWorldbook = null;
    _cache[key] = loaded;
    return loaded;
  }

  Future<ResourceCatalogSnapshot> _load({
    bool projectStPreset = false,
    String? characterId,
    String? presetId,
    bool useDefaultPreset = true,
    PromptGenerationMode? generationMode,
  }) => _run((directory) async {
    final base = await _loadCurrent(directory);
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
  }) => _publishEdit(
    (current) => _applyEdit(current, edit),
    beforePublish: beforePublish,
    publicationGate: publicationGate,
  );

  Future<ResourceCatalogSnapshot> _publishEdit(
    Future<ResourceCatalogSnapshot> Function(ResourceCatalogSnapshot current)
    prepare, {
    Future<void> Function(ResourceCatalogSnapshot)? beforePublish,
    void Function()? publicationGate,
  }) async {
    final changed = await _run((directory) async {
      final key = _cacheKey(directory);
      final current = await _loadCurrent(directory);
      final next = await prepare(current);
      await beforePublish?.call(current);
      try {
        await _sqliteStore.commitEdit(
          directory,
          current,
          next,
          publicationGate: publicationGate,
        );
      } catch (_) {
        _cache.remove(key);
        rethrow;
      }
      if (_lastWorldbook?.key == key) _lastWorldbook = null;
      _cache[key] = next;
      return next;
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
  }) => _append(drafts, expectedRevision: expectedRevision);

  @override
  Future<ResourceCatalogSnapshot> appendGuarded(
    List<CatalogResource> drafts, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _append(
    drafts,
    expectedRevision: expectedRevision,
    publicationGate: () => _checkPublication(checkCurrent),
  );

  Future<ResourceCatalogSnapshot> _append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
    void Function()? publicationGate,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.append,
      drafts: drafts,
      expectedRevision: expectedRevision,
    ),
    publicationGate: publicationGate,
  );

  @override
  Future<ResourceCatalogSnapshot> replaceGlobalRegexCollectionGuarded(
    List<RegexRule> items, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) {
    // 排队前固定输入；纯计算仅捕获可发送的数据，不捕获仓储和发布租约。
    final copied = List<RegexRule>.unmodifiable(items);
    return _publishEdit(
      (current) => _replaceGlobalRegexCollection(
        current,
        copied,
        expectedRevision: expectedRevision,
      ),
      publicationGate: () => _checkPublication(checkCurrent),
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
    publicationGate: () => _checkPublication(checkCurrent),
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
    publicationGate: () => _checkPublication(checkCurrent),
  );

  @override
  Future<ResourceCatalogSnapshot> deleteGuarded(
    CatalogResource resource, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _delete(
    resource,
    expectedRevision: expectedRevision,
    publicationGate: () => _checkPublication(checkCurrent),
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
      try {
        await trash.moveToTrash(
          TrashItem.forDeletion(
            category: snapshot.$1,
            originalId: stored.id,
            title: stored.name,
            payload: snapshot.$2,
          ),
        );
      } catch (error, stackTrace) {
        // 回收站快照超出容量或写入失败时不阻断资源删除（例如超大世界书超出回收站单条 4MB 限额）。
        developer.log(
          '资源移入回收站失败，降级为直接删除',
          name: 'Nyx.chat_resources',
          level: 900,
          error: error,
          stackTrace: stackTrace,
        );
      }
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

  @override
  Future<ResourceCatalogSnapshot> setDefaultPresetGuarded(
    String? id, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.setDefault,
      presetId: id,
      expectedRevision: expectedRevision,
    ),
    publicationGate: () => _checkPublication(checkCurrent),
  );

  @override
  Future<ResourceCatalogSnapshot> setDefaultWorldbooksGuarded(
    List<String> ids, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.setDefaultWorldbooks,
      worldbookIds: ids,
      expectedRevision: expectedRevision,
    ),
    publicationGate: () => _checkPublication(checkCurrent),
  );

  @override
  Future<ResourceCatalogSnapshot> setCharacterWorldbooksGuarded(
    String characterId,
    String? primaryId,
    List<String> additionalIds, {
    required int expectedRevision,
    required void Function() checkCurrent,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.setCharacterWorldbooks,
      characterId: characterId,
      primaryWorldbookId: primaryId,
      worldbookIds: additionalIds,
      expectedRevision: expectedRevision,
    ),
    publicationGate: () => _checkPublication(checkCurrent),
  );

  @override
  Future<ResourceCatalogSnapshot> clearCharacterWorldbooks(
    String characterId, {
    required int expectedRevision,
  }) => _edit(
    ResourceCatalogEdit(
      ResourceCatalogEditKind.clearCharacterWorldbooks,
      characterId: characterId,
      expectedRevision: expectedRevision,
    ),
  );

  void _checkPublication(void Function() checkCurrent) {
    try {
      checkCurrent();
    } catch (error, stackTrace) {
      throw _CatalogPublicationRejected(error, stackTrace);
    }
  }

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

Future<ResourceCatalogSnapshot> _applyEdit(
  ResourceCatalogSnapshot current,
  ResourceCatalogEdit edit,
) => runResourceCatalogWork(edit.inputSize, () {
  if (current.revision >= ResourceCatalogLimits.revision) {
    throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
  }
  final next = edit.apply(current);
  ResourceCatalogMapper.validateCatalogInvariants(next);
  return next;
});

// 整批准备仍在目录串行段内；此闭包只把快照与不可变输入发送到计算 isolate。
Future<ResourceCatalogSnapshot> _replaceGlobalRegexCollection(
  ResourceCatalogSnapshot current,
  List<RegexRule> items, {
  required int expectedRevision,
}) => runResourceCatalogWork(
  ResourceCatalogEdit(
    ResourceCatalogEditKind.append,
    drafts: items,
  ).inputSize,
  () {
    if (expectedRevision < 0 ||
        expectedRevision > ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    if (current.revision != expectedRevision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
    if (current.revision >= ResourceCatalogLimits.revision) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    ResourceCatalogMapper.validateCatalogInvariants(current);
    final globals = {
      for (final rule in current.regexRules)
        if (rule.scriptType == RegexScriptType.global) rule.id: rule,
    };
    final occupied = {
      for (final kind in ResourceKind.values)
        for (final resource in current.resources(kind)) resource.id,
    };
    if (items.length > ResourceCatalogLimits.resourcesPerKind) {
      throw const ResourceCatalogException(ResourceCatalogIssue.tooLarge);
    }
    final seen = <String>{};
    final revision = current.revision + 1;
    final replacements = <RegexRule>[];
    for (final item in items) {
      ResourceCatalogMapper.validateResource(item);
      if (item.scriptType != RegexScriptType.global) {
        throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
      }
      if (!seen.add(item.id)) {
        throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
      }
      final stored = globals[item.id];
      if (stored == null) {
        if (occupied.contains(item.id) || item.revision != 0) {
          throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
        }
        replacements.add(item.withRevision(revision));
      } else {
        if (stored.revision != item.revision) {
          throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
        }
        replacements.add(item == stored ? stored : item.withRevision(revision));
      }
    }
    final rules = <RegexRule>[];
    var inserted = false;
    for (final rule in current.regexRules) {
      if (rule.scriptType == RegexScriptType.global) {
        if (!inserted) {
          rules.addAll(replacements);
          inserted = true;
        }
      } else {
        rules.add(rule);
      }
    }
    if (!inserted) rules.addAll(replacements);
    final next = current.copyWith(revision: revision, regexRules: rules);
    ResourceCatalogMapper.validateCatalogInvariants(next);
    return next;
  },
);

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
