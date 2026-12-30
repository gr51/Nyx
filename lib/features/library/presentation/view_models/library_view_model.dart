// 加载角色库、持久化整理信息，并管理组合搜索、筛选与排序状态。
import 'package:flutter/foundation.dart';

import '../../data/repositories/built_in_characters.dart';
import '../../domain/repositories/read_only_character_catalog.dart';
import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_organization.dart';
import '../../domain/repositories/character_repository.dart';

enum LibraryFilter { all, v3, v2, v1, lorebook }

enum LibrarySort { libraryOrder, name, favoritesFirst }

/// Page-local state for the character library.
///
/// Navigation belongs to the app shell; this view model only owns what the
/// library page itself must rebuild for.
class LibraryViewModel extends ChangeNotifier {
  LibraryViewModel({this._repository, this._testCatalog});

  final CharacterRepository? _repository;
  final ReadOnlyCharacterCatalog? _testCatalog;
  List<CharacterCard> _imported = const [];
  List<CharacterCard> _testDefaults = const [];
  bool _loadFailed = false;
  bool _testLoadFailed = false;
  bool _loading = false;
  bool _disposed = false;
  String? _exportingId;
  int _loadRequest = 0;
  Future<void>? _inFlightLoad;
  bool _reloadRequested = false;
  String _query = '';
  LibraryFilter _filter = LibraryFilter.all;
  Map<String, CharacterOrganization> _organization = const {};
  final _saving = <String>{};
  bool _organizationLoadFailed = false;
  bool _organizationLoaded = false;
  int _organizationRevision = 0;
  bool _favoritesOnly = false;
  String? _tag;
  TestCharacterSource? _source;
  LibrarySort _sort = LibrarySort.libraryOrder;

  String get query => _query;
  LibraryFilter get filter => _filter;
  bool get loadFailed => _loadFailed;
  bool get testLoadFailed => _testLoadFailed;
  bool get hasTestCharacters => _testDefaults.isNotEmpty;
  bool get loading => _loading;
  bool get organizationLoadFailed => _organizationLoadFailed;
  bool get favoritesOnly => _favoritesOnly;
  String? get tag => _tag;
  TestCharacterSource? get source => _source;
  LibrarySort get sort => _sort;
  bool get hasConstraints =>
      _query.isNotEmpty ||
      _filter != LibraryFilter.all ||
      _favoritesOnly ||
      _tag != null ||
      _source != null;
  List<CharacterCard> get _characters => [
    ..._imported,
    ..._testDefaults,
    ...builtInCharacters,
  ];
  int get totalCount => _characters.length;

  CharacterCard? find(String id) {
    for (final card in _characters) {
      if (card.id == id) return card;
    }
    return null;
  }

  CharacterOrganization organizationFor(CharacterCard card) =>
      _organization[card.id] ?? CharacterOrganization();

  bool canOrganize(CharacterCard card) =>
      !_disposed &&
      !_loading &&
      !removalOpen &&
      _repository != null &&
      _organizationLoaded &&
      !_organizationLoadFailed &&
      !_saving.contains(card.id);

  List<String> tagsFor(CharacterCard card) {
    final tags = <String, String>{};
    for (final value in [...card.tags, ...organizationFor(card).tags]) {
      final tag = value.trim();
      if (tag.isNotEmpty) tags.putIfAbsent(tag.toLowerCase(), () => tag);
    }
    return List.unmodifiable(tags.values);
  }

  List<String> get availableTags {
    final tags = <String, String>{};
    for (final card in _characters) {
      for (final tag in tagsFor(card)) {
        tags.putIfAbsent(tag.toLowerCase(), () => tag);
      }
    }
    final result = tags.values.toList()
      ..sort(
        (first, second) => first.toLowerCase().compareTo(second.toLowerCase()),
      );
    return result;
  }

  String? _removalId;
  bool _removing = false;
  bool _removalFailed = false;
  bool get removing => _removing;
  bool get removalFailed => _removalFailed;
  bool get removalOpen => _removalId != null;
  bool canRemove(CharacterCard card) => !_disposed && !_loading &&
      _exportingId == null && _removalId == null && _repository != null &&
      !_saving.contains(card.id) && card.source == TestCharacterSource.imported &&
      _imported.any((current) => current.id == card.id);

  bool beginRemoval(CharacterCard card) {
    if (!canRemove(card)) return false;
    _removalId = card.id;
    _removalFailed = false;
    notifyListeners();
    return true;
  }

  void cancelRemoval() {
    if (_disposed || _removing) return;
    _removalId = null;
    _removalFailed = false;
    notifyListeners();
  }

  Future<bool> confirmRemoval() async {
    final id = _removalId;
    if (_disposed || _removing || id == null) return false;
    _removing = true;
    _removalFailed = false;
    notifyListeners();
    try {
      await _repository!.deleteImported(id);
      if (_disposed) return false;
      _loadRequest++;
      _loading = false;
      _imported = _imported.where((card) => card.id != id).toList();
      _removalId = null;
      return true;
    } on Exception {
      _removalFailed = true;
      return false;
    } finally {
      _removing = false;
      if (!_disposed) notifyListeners();
    }
  }

  bool get canExport => _repository != null;
  bool get canChooseExportFormat => _repository is CharacterFormatExportRepository;
  String? get exportingId => _exportingId;

  // 素材是否齐全由仓库在导出时校验；没有头像不影响格式选择。
  bool canExportCharx(CharacterCard card) =>
      canChooseExportFormat && card.source != TestCharacterSource.test;

  Future<CharacterExportResult?> exportCard(
    CharacterCard card, {
    CharacterExportFormat format = CharacterExportFormat.json,
  }) async {
    if (_disposed || _exportingId != null || removalOpen) return null;
    final repository = _repository;
    if (repository == null) {
      throw const CharacterExportException(CharacterExportIssue.unavailable);
    }
    _exportingId = card.id;
    notifyListeners();
    try {
      if (format == CharacterExportFormat.json) {
        return await repository.exportCard(card);
      }
      if (repository case final CharacterFormatExportRepository exporter) {
        return await exporter.exportCardAs(card, format);
      }
      throw const CharacterExportException(CharacterExportIssue.unsupportedFormat);
    } on CharacterExportException {
      rethrow;
    } on Exception {
      throw const CharacterExportException(CharacterExportIssue.saveFailed);
    } finally {
      _exportingId = null;
      if (!_disposed) notifyListeners();
    }
  }

  Iterable<CharacterCard> get visibleCharacters {
    final query = _query.trim().toLowerCase();
    final result = _characters
        .where(
          (card) =>
              _matchesFilter(card) &&
              (!_favoritesOnly || organizationFor(card).isFavorite) &&
              (_source == null || card.source == _source) &&
              (_tag == null ||
                  tagsFor(
                    card,
                  ).any((tag) => tag.toLowerCase() == _tag!.toLowerCase())) &&
              (query.isEmpty ||
                  card.name.toLowerCase().contains(query) ||
                  card.creator.toLowerCase().contains(query) ||
                  tagsFor(card)
                      .any((tag) => tag.toLowerCase().contains(query))),
        )
        .toList();
    if (_sort != LibrarySort.libraryOrder) {
      result.sort((first, second) {
        if (_sort == LibrarySort.favoritesFirst) {
          final favoriteOrder =
              (organizationFor(second).isFavorite ? 1 : 0) -
              (organizationFor(first).isFavorite ? 1 : 0);
          if (favoriteOrder != 0) return favoriteOrder;
        }
        final nameOrder = first.name.toLowerCase().compareTo(
          second.name.toLowerCase(),
        );
        return nameOrder == 0 ? first.id.compareTo(second.id) : nameOrder;
      });
    }
    return result;
  }

  bool _matchesFilter(CharacterCard card) => switch (_filter) {
    LibraryFilter.all => true,
    LibraryFilter.v3 => card.format == CharacterCardFormat.v3,
    LibraryFilter.v2 => card.format == CharacterCardFormat.v2,
    LibraryFilter.v1 => card.format == CharacterCardFormat.v1,
    LibraryFilter.lorebook => card.hasLorebook,
  };

  /// 导入或保存单张角色卡后直接增量更新列表，避免触发全库重读与重复解码。
  void upsertImported(CharacterCard card) {
    if (_disposed) return;
    final next = [
      for (final current in _imported)
        if (current.id != card.id) current,
      card,
    ];
    next.sort((first, second) {
      final order = first.name.toLowerCase().compareTo(
        second.name.toLowerCase(),
      );
      return order == 0 ? first.id.compareTo(second.id) : order;
    });
    _imported = List.unmodifiable(next);
    notifyListeners();
  }

  Future<void> loadImported() {
    final existing = _inFlightLoad;
    if (existing != null) {
      _reloadRequested = true;
      return existing;
    }
    final future = _runLoadImportedLoop();
    _inFlightLoad = future;
    return future;
  }

  Future<void> _runLoadImportedLoop() async {
    try {
      do {
        _reloadRequested = false;
        await _loadImportedOnce();
      } while (_reloadRequested && !_disposed);
    } finally {
      _inFlightLoad = null;
    }
  }

  Future<void> _loadImportedOnce() async {
    final request = ++_loadRequest;
    _loading = true;
    _loadFailed = false;
    _testLoadFailed = false;
    notifyListeners();

    try {
      final imported =
          await _repository?.loadImported() ?? const <CharacterCard>[];
      if (request == _loadRequest) _imported = imported;
    } on Exception {
      if (request == _loadRequest) _loadFailed = true;
    }
    try {
      final revision = _organizationRevision;
      final organization =
          await _repository?.loadOrganization() ??
          const <String, CharacterOrganization>{};
      if (request == _loadRequest && revision == _organizationRevision) {
        _organization = organization;
        _organizationLoaded = true;
        _organizationLoadFailed = false;
      }
    } on Exception {
      if (request == _loadRequest) _organizationLoadFailed = true;
    }
    try {
      final testDefaults =
          await _testCatalog?.load() ?? const <CharacterCard>[];
      if (request == _loadRequest) _testDefaults = testDefaults;
    } on Exception {
      if (request == _loadRequest) {
        _testDefaults = const [];
        _testLoadFailed = true;
      }
    } finally {
      if (request == _loadRequest) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  void updateQuery(String value) {
    if (value == _query) return;
    _query = value;
    notifyListeners();
  }

  void clearQuery() {
    if (_query.isEmpty) return;
    _query = '';
    notifyListeners();
  }

  void updateFilter(LibraryFilter value) {
    if (value == _filter) return;
    _filter = value;
    notifyListeners();
  }

  void updateFavoritesOnly(bool value) {
    if (_favoritesOnly == value) return;
    _favoritesOnly = value;
    notifyListeners();
  }

  void updateTag(String? value) {
    if (_tag == value) return;
    _tag = value;
    notifyListeners();
  }

  void updateSource(TestCharacterSource? value) {
    if (_source == value) return;
    _source = value;
    notifyListeners();
  }

  void updateSort(LibrarySort value) {
    if (_sort == value) return;
    _sort = value;
    notifyListeners();
  }

  void resetFilters() {
    _query = '';
    _filter = LibraryFilter.all;
    _favoritesOnly = false;
    _tag = null;
    _source = null;
    _sort = LibrarySort.libraryOrder;
    notifyListeners();
  }

  Future<bool> toggleFavorite(CharacterCard card) =>
      _updateOrganization(card, isFavorite: !organizationFor(card).isFavorite);

  Future<bool> updateTags(CharacterCard card, List<String> tags) =>
      _updateOrganization(card, tags: tags);

  Future<bool> _updateOrganization(
    CharacterCard card, {
    bool? isFavorite,
    List<String>? tags,
  }) async {
    if (!canOrganize(card)) return false;
    _saving.add(card.id);
    _organizationRevision++;
    notifyListeners();
    try {
      final next = await _repository!.updateOrganization(
        card.id,
        isFavorite: isFavorite,
        tags: tags,
      );
      if (_disposed) return false;
      _organization = {..._organization, card.id: next};
      return true;
    } on Exception {
      return false;
    } finally {
      _saving.remove(card.id);
      _organizationRevision++;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _loadRequest++;
    super.dispose();
  }
}
