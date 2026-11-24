// 加载角色库的用户导入与临时测试卡，并管理搜索和格式筛选状态。
import 'package:flutter/foundation.dart';

import '../../data/repositories/built_in_characters.dart';
import '../../data/repositories/test_character_catalog.dart';
import '../../domain/models/character_card.dart';
import '../../domain/repositories/character_repository.dart';

enum LibraryFilter { all, v3, v2, lorebook }

/// Page-local state for the character library.
///
/// Navigation belongs to the app shell; this view model only owns what the
/// library page itself must rebuild for.
class LibraryViewModel extends ChangeNotifier {
  LibraryViewModel({this._repository, this._testCatalog});

  final CharacterRepository? _repository;
  final TestCharacterCatalog? _testCatalog;
  List<CharacterCard> _imported = const [];
  List<CharacterCard> _testDefaults = const [];
  bool _loadFailed = false;
  bool _testLoadFailed = false;
  bool _loading = false;
  int _loadRequest = 0;
  String _query = '';
  LibraryFilter _filter = LibraryFilter.all;

  String get query => _query;
  LibraryFilter get filter => _filter;
  bool get loadFailed => _loadFailed;
  bool get testLoadFailed => _testLoadFailed;
  bool get loading => _loading;

  Iterable<CharacterCard> get visibleCharacters {
    final query = _query.trim().toLowerCase();
    return [..._imported, ..._testDefaults, ...builtInCharacters].where(
      (card) =>
          _matchesFilter(card) &&
          (query.isEmpty ||
              card.name.toLowerCase().contains(query) ||
              card.tags.any((tag) => tag.toLowerCase().contains(query))),
    );
  }

  bool _matchesFilter(CharacterCard card) => switch (_filter) {
    LibraryFilter.all => true,
    LibraryFilter.v3 => card.format == CharacterCardFormat.v3,
    LibraryFilter.v2 => card.format == CharacterCardFormat.v2,
    LibraryFilter.lorebook => card.hasLorebook,
  };

  Future<void> loadImported() async {
    final request = ++_loadRequest;
    _loading = true;
    _loadFailed = false;
    _testLoadFailed = false;
    notifyListeners();

    try {
      final imported = await _repository?.loadImported() ?? const <CharacterCard>[];
      if (request == _loadRequest) _imported = imported;
    } on Exception {
      if (request == _loadRequest) _loadFailed = true;
    }
    try {
      final testDefaults = await _testCatalog?.load() ?? const <CharacterCard>[];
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

  @override
  void dispose() {
    _loadRequest++;
    super.dispose();
  }
}
