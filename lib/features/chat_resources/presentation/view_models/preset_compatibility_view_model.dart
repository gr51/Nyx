// 将预设静态诊断和角色顺序映射为简短交互状态，不写共享目录或会话。
import 'package:flutter/foundation.dart';

import '../../data/services/st_preset_context.dart';
import '../../data/services/st_preset_importer.dart';
import '../../domain/models/resource_catalog_snapshot.dart';

final class PresetCompatibilityViewModel extends ChangeNotifier {
  PresetCompatibilityViewModel(
    Preset preset, {
    this.currentCharacter = false,
    this.characterId,
  }) {
    update(preset);
  }

  final bool currentCharacter;
  final String? characterId;
  Preset? _preset;
  List<String?> _owners = const [];
  List<String> _messages = const [];
  String? _error;
  String? _orderLabel;

  Preset? get preset => _preset;
  List<String?> get owners => _owners;
  List<String> get messages => _messages;
  String? get error => _error;
  String? get orderLabel => _orderLabel;
  bool get imported => _preset?.stSource != null;
  int get selectedOrder => _owners.indexOf(_preset?.stSource?.characterId);
  bool get canSelectOrder => imported && !currentCharacter &&
      (_preset?.stSource?.characterId != null || _owners.length > 2 ||
          _owners.any((owner) => owner != null &&
              owner != '100001' && owner != '100000'));

  void update(Preset preset) {
    try {
      final contextual = currentCharacter
          ? selectStPresetCharacter(preset, characterId: characterId) : preset;
      final owners = stPresetOrderOwners(contextual);
      final selected = contextual.stSource?.characterId;
      final fields = diagnoseStPreset(contextual).map((item) => item.field).toSet();
      _preset = contextual;
      _owners = List.unmodifiable([
        null,
        if (selected != null && !owners.contains(selected)) selected,
        ...owners,
      ]);
      _messages = _compatibilityMessages(fields);
      _orderLabel = contextual.stSource == null ? null
          : fields.contains('prompt_order_unmatched') ||
              fields.contains('prompt_order_missing') ? null
          : selected != null && owners.contains(selected)
              ? orderChoiceLabel(selected)
              : '共享顺序';
      _error = null;
    } catch (_) {
      _preset = null;
      _owners = const [];
      _messages = const [];
      _orderLabel = null;
      _error = '无法读取预设兼容信息，请重新导入原文件。';
    }
    notifyListeners();
  }

  /// The caller supplies the whole unsaved draft, not the last persisted value.
  /// The returned draft must be saved through that caller's existing scope.
  Preset? selectOrder(Preset draft, int index) {
    if (!canSelectOrder || index < 0 || index >= _owners.length) return null;
    try {
      final next = selectStPresetCharacter(draft, characterId: _owners[index]);
      update(next);
      return _error == null ? next : null;
    } catch (_) {
      _error = '无法切换顺序，当前编辑已保留；请撤销冲突修改后重试。';
      notifyListeners();
      return null;
    }
  }

  String orderChoiceLabel(String? owner) => switch (owner) {
    null => '共享顺序（自动）',
    '100001' => '共享顺序 · 100001',
    '100000' => '共享顺序 · 100000',
    _ when currentCharacter && owner == characterId => '当前角色顺序',
    _ => '角色顺序 · ${owner.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '')}',
  };
}

List<String> _compatibilityMessages(Set<String> fields) {
  final remaining = Set.of(fields);
  bool take(Set<String> group) {
    final found = remaining.any(group.contains);
    remaining.removeAll(group);
    return found;
  }
  return [
    if (take({'openai_max_context'}))
      '原文件的上下文上限（openai_max_context）无效或不受支持，未采用；请修正后重新导入。',
    if (take({'prompt_order_missing', 'prompt_order_unmatched'}))
      '未找到匹配的原文顺序；请检查共享顺序与开关。',
    if (take({'injection_trigger'}))
      '仅执行普通生成；续写、代答等触发条件保留但不执行。',
    if (take({'required_history'}))
      '对话记录将保持启用。',
    if (take({
      'unknown_document_field', 'unknown_prompt_field',
      'unknown_order_owner_field', 'unknown_order_entry_field',
    }))
      '额外字段仅保留原文，不参与请求。',
    if (take({
      'temperature', 'top_p', 'frequency_penalty', 'presence_penalty',
      'openai_max_tokens', 'new_chat_prompt', 'new_example_chat_prompt',
      'squash_system_messages', 'name',
    }))
      '部分参数已采用兼容值，请检查采样与格式。',
    if (remaining.isNotEmpty)
      '部分提示词无法执行，原文保留；请在原文件修正后重新导入。',
  ];
}
