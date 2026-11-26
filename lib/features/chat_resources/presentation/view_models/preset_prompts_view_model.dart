// 管理预设条目搜索、稳定身份编辑、复制和缺失内置恢复，不写目录或会话。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/preset_rules.dart';

class PresetPromptsViewModel extends ChangeNotifier {
  PresetPromptsViewModel(
    List<PresetPrompt> prompts, {
    this._newId = newOpaqueId,
  }) : _prompts = List.of(prompts);
  final List<PresetPrompt> _prompts;
  final String Function() _newId;
  String _query = '';
  List<PresetPrompt> get prompts => List.unmodifiable(_prompts);
  bool get isSearching => _query.isNotEmpty;
  bool get canAdd => _prompts.length < ResourceCatalogLimits.prompts;
  List<PresetPrompt> get visiblePrompts => [
    for (final prompt in _prompts)
      if ([
        prompt.name,
        prompt.content,
        prompt.id,
      ].any((text) => text.toLowerCase().contains(_query)))
        prompt,
  ];
  List<PresetSlot> get missingSlots => [
    for (final slot in PresetSlot.values)
      if (!_prompts.any((p) => p.slot == slot)) slot,
  ];
  /// Replaces the detached projection after an explicit owner-order change.
  /// The context service already applied the existing draft before projecting.
  void replacePrompts(List<PresetPrompt> prompts) {
    _prompts
      ..clear()
      ..addAll(prompts);
    notifyListeners();
  }

  void search(String query) {
    final value = query.trim().toLowerCase();
    if (value == _query) return;
    _query = value;
    notifyListeners();
  }

  PresetPrompt? promptById(String id) {
    for (final prompt in _prompts) {
      if (prompt.id == id) return prompt;
    }
    return null;
  }

  int contentLimitFor(String? id) {
    final length = _prompts
        .where((p) => p.id != id)
        .fold(0, (sum, p) => sum + p.content.length);
    return (ResourceCatalogLimits.presetContent - length).clamp(
      0,
      ResourceCatalogLimits.promptContent,
    );
  }

  String? updatePrompt(String id, PresetPrompt prompt) {
    final index = _prompts.indexWhere((p) => p.id == id);
    if (index < 0 || prompt.id != id || prompt.slot != _prompts[index].slot) {
      return '提示词已变更，请重新打开。';
    }
    return _apply(List.of(_prompts)..[index] = prompt);
  }

  String? remove(String id) {
    if (promptById(id)?.slot != null) return '只能删除自定义提示词。';
    return _apply(_prompts.where((p) => p.id != id).toList());
  }

  String? add(PresetPrompt prompt) {
    if (prompt.slot != null) return '请通过恢复入口添加内置提示词。';
    final at = _prompts.indexWhere((p) => p.slot == PresetSlot.history);
    return _apply(
      List.of(_prompts)..insert(at < 0 ? _prompts.length : at, prompt),
    );
  }

  void toggle(String id, bool enabled) {
    final at = _prompts.indexWhere((p) => p.id == id);
    if (at < 0 || _prompts[at].slot == PresetSlot.history) return;
    _prompts[at] = _prompts[at].copyWith(enabled: enabled);
    notifyListeners();
  }

  void reorder(int from, int to) {
    if (isSearching ||
        from < 0 ||
        from >= _prompts.length ||
        to < 0 ||
        to >= _prompts.length) {
      return;
    }
    _prompts.insert(to, _prompts.removeAt(from));
    notifyListeners();
  }

  String? duplicate(String id) {
    final source = promptById(id);
    if (source == null || source.slot != null) return '只能复制自定义提示词。';
    final fresh = _freshId();
    if (fresh == null) return '无法生成提示词身份，请重试。';
    final name = source.name.runes
        .take(ResourceCatalogLimits.name - 8)
        .map(String.fromCharCode)
        .join();
    final copy = PresetPrompt(
      id: fresh,
      name: '$name（副本）',
      content: source.content,
      role: source.role,
      enabled: source.enabled,
      depth: source.depth,
      order: source.order,
      cardOverride: source.cardOverride,
    );
    return _apply(
      List.of(_prompts)..insert(_prompts.indexOf(source) + 1, copy),
    );
  }

  String? restoreMissing(PresetSlot slot) {
    if (!missingSlots.contains(slot)) return '此内置提示词已存在。';
    final defaults = standardPresetPrompts();
    final source = defaults.firstWhere((p) => p.slot == slot);
    final id = _freshId();
    if (id == null) return '无法生成提示词身份，请重试。';
    final next = List.of(_prompts);
    var insertion = next.length;
    for (final following in defaults.skip(defaults.indexOf(source) + 1)) {
      final at = next.indexWhere((p) => p.slot == following.slot);
      if (at >= 0) {
        insertion = at;
        break;
      }
    }
    next.insert(
      insertion,
      PresetPrompt(
        id: id,
        name: source.name,
        slot: source.slot,
        role: source.role,
        content: source.content,
        enabled: source.enabled,
        depth: source.depth,
        order: source.order,
        cardOverride: source.cardOverride,
      ),
    );
    return _apply(next);
  }

  String? _freshId() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = _newId();
      if (ResourceCatalogLimits.validId(id) && promptById(id) == null) {
        return id;
      }
    }
    return null;
  }

  String? _apply(List<PresetPrompt> next) {
    final problem = checkPreset(Preset(id: 'draft', name: '', prompts: next));
    if (problem != null) {
      return problem == PresetProblem.tooLarge
          ? '提示词数量或总长度超出限制。'
          : '提示词结构无效，请检查后重试。';
    }
    _prompts
      ..clear()
      ..addAll(next);
    notifyListeners();
    return null;
  }
}
