// 管理世界书词条草稿、稳定身份多选及总量限额，不执行持久化或依赖界面组件。
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/worldbook_entry.dart';

class WorldbookEditorViewModel extends ChangeNotifier {
  WorldbookEditorViewModel(
    List<WorldbookEntry> entries, {
    this._newId = newOpaqueId,
  }) : _entries = List.of(entries);
  static const searchFrom = 8;
  final List<WorldbookEntry> _entries;
  final String Function() _newId;
  final Set<String> _selectedIds = {};
  String _query = '';
  bool _selecting = false;
  List<WorldbookEntry> get entries => List.unmodifiable(_entries);
  Set<String> get selectedIds => Set.unmodifiable(_selectedIds);
  bool get selecting => _selecting;
  bool get searchable => _entries.length >= searchFrom || _query.isNotEmpty;
  List<WorldbookEntry> get shown => [
    for (final entry in _entries)
      if ([
        entry.name,
        entry.content,
        ...entry.keys,
        ...entry.secondaryKeys,
      ].any((text) => text.toLowerCase().contains(_query)))
        entry,
  ];
  List<WorldbookEntry> get selected => [
    for (final entry in _entries)
      if (_selectedIds.contains(entry.id)) entry,
  ];
  int get hiddenSelectedCount =>
      selected.length -
      shown.where((entry) => _selectedIds.contains(entry.id)).length;
  int get _contentLength =>
      _entries.fold(0, (total, entry) => total + entry.content.length);
  String? get addProblem => _entries.length >= ResourceCatalogLimits.entries
      ? '词条数量已达上限。'
      : _contentLength >= ResourceCatalogLimits.worldbookContent
      ? '词条正文总长度已达上限。'
      : null;
  int contentLimitFor([String? id]) => math.max(
    0,
    math.min(
      ResourceCatalogLimits.entryContent,
      ResourceCatalogLimits.worldbookContent -
          _contentLength +
          (entryById(id)?.content.length ?? 0),
    ),
  );
  WorldbookEntry? entryById(String? id) {
    for (final entry in _entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  String? _freshId() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = _newId();
      if (ResourceCatalogLimits.validId(id) && entryById(id) == null) return id;
    }
    return null;
  }

  WorldbookEntry? newEntry() {
    final id = _freshId();
    return id == null ? null : WorldbookEntry(id: id);
  }

  void search(String query) {
    final value = query.trim().toLowerCase();
    if (_query == value) return;
    _query = value;
    notifyListeners();
  }

  void setSelecting(bool value) {
    _selecting = value;
    if (!value) _selectedIds.clear();
    notifyListeners();
  }

  void toggleSelection(String id) {
    if (!_selecting || entryById(id) == null) return;
    if (!_selectedIds.add(id)) _selectedIds.remove(id);
    notifyListeners();
  }

  void selectShown([Iterable<String>? visibleIds]) {
    if (!_selecting) return;
    _selectedIds.addAll(visibleIds ?? shown.map((entry) => entry.id));
    notifyListeners();
  }

  void clearSelection() {
    _selectedIds.clear();
    notifyListeners();
  }

  void setEnabled(Iterable<String> ids, bool enabled) {
    final targets = ids.toSet();
    for (var index = 0; index < _entries.length; index++) {
      final entry = _entries[index];
      if (targets.contains(entry.id)) {
        _entries[index] = entry.copyWith(enabled: enabled);
      }
    }
    notifyListeners();
  }

  void remove(Iterable<String> ids) {
    final targets = ids.toSet();
    _entries.removeWhere((entry) => targets.contains(entry.id));
    _selectedIds.removeAll(targets);
    notifyListeners();
  }

  String? add(WorldbookEntry entry) {
    final problem = addProblem;
    if (problem != null) return problem;
    if (entry.content.length > contentLimitFor()) return '词条正文总长度超出限制。';
    if (entryById(entry.id) != null) return '词条身份重复，请重新添加。';
    _entries.add(entry);
    notifyListeners();
    return null;
  }

  String? update(String id, WorldbookEntry value) {
    final index = _entries.indexWhere((entry) => entry.id == id);
    if (index < 0) return '词条已不存在。';
    if (value.content.length > contentLimitFor(id)) return '词条正文总长度超出限制。';
    _entries[index] = value.copyWith(id: id);
    notifyListeners();
    return null;
  }

  String? duplicate(String id) {
    final source = entryById(id);
    if (source == null) return '词条已不存在。';
    final problem = addProblem;
    if (problem != null) return problem;
    if (source.content.length > contentLimitFor()) return '词条正文总长度超出限制。';
    final fresh = _freshId();
    if (fresh == null) return '无法生成词条身份，请重试。';
    final index = _entries.indexWhere((entry) => entry.id == id);
    _entries.insert(index + 1, source.copyWith(id: fresh));
    notifyListeners();
    return null;
  }
}
