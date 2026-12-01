// 将预设静态诊断和角色顺序映射为简短交互状态，不写共享目录或会话。
import 'package:flutter/foundation.dart';

import '../../data/services/st_preset_context.dart';
import '../../data/services/st_preset_exporter.dart';
import '../../data/services/st_preset_importer.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/repositories/resource_export_repository.dart';

/// Upgrade old normal-only editor bindings without writing the resource. If
/// existing edits conflict with the archive, keep the draft available to fix.
Preset preparePresetEditorDraft(Preset preset) {
  final source = preset.stSource;
  if (source == null ||
      source.bindingVersion == StPresetBindingVersion.generationModes) {
    return preset;
  }
  try {
    return selectStPresetCharacter(preset, characterId: source.characterId);
  } on ResourceImportException {
    return preset;
  } on ResourceExportException {
    return preset;
  }
}

/// Reject edits that cannot be merged back into the ST archive, such as
/// restoring a built-in over a skipped source definition.
String? validatePresetArchiveEdits(Preset draft) {
  if (draft.stSource == null) return null;
  try {
    StPresetExporter.encode(draft);
    return null;
  } on ResourceExportException catch (error) {
    return error.issue == ResourceExportIssue.tooLarge
        ? '预设超出文件限制，请减少提示词或缩短正文。'
        : '改动与酒馆原文冲突。请撤销冲突的恢复、删除或排序操作后重试。';
  }
}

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
      _messages = _compatibilityMessages(
        fields,
        currentCharacter: currentCharacter,
      );
      _orderLabel = contextual.stSource == null ? null
          : fields.contains('prompt_order_unmatched') ||
              fields.contains('prompt_order_missing') ? null
          : selected != null && owners.contains(selected)
              ? orderChoiceLabel(selected)
              : '共享顺序';
      _error = null;
    } catch (error) {
      _preset = null;
      _owners = const [];
      _messages = const [];
      _orderLabel = null;
      _error = switch (error) {
        ResourceImportException(issue: ResourceImportIssue.tooLarge) ||
        ResourceExportException(issue: ResourceExportIssue.tooLarge) =>
          '预设超出限制，请精简原文件后重新导入。',
        ResourceExportException() when currentCharacter =>
          '此预设的编辑与酒馆原文冲突。请改选预设，或在工坊修正。',
        ResourceExportException() =>
          '当前编辑无法写回酒馆原文；可放弃冲突的修改。',
        _ => '无法读取预设兼容信息，请重新导入原文件。',
      };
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
    '100001' => '共享顺序 1',
    '100000' => '共享顺序 2',
    _ when currentCharacter && owner == characterId => '当前角色顺序',
    // 原文角色顺序以内部编号区分，界面按出现次序编号。
    _ => '角色顺序 ${_owners.where((item) => item != null && item != '100001' && item != '100000').toList().indexOf(owner) + 1}',
  };
}

List<String> _compatibilityMessages(
  Set<String> fields, {
  required bool currentCharacter,
}) {
  final remaining = Set.of(fields);
  bool take(Set<String> group) {
    final found = remaining.any(group.contains);
    remaining.removeAll(group);
    return found;
  }
  return [
    if (take({'openai_max_context'}))
      '原文件的上下文上限无效，未采用；请修正后重新导入。',
    if (take({'prompt_order_missing', 'prompt_order_unmatched'}))
      currentCharacter
          ? '当前角色没有可用的提示词顺序。可改选预设，或在工坊设置共享顺序。'
          : '未找到匹配的提示词顺序。可在工坊选择原文顺序或设置共享顺序。',
    if (take({'injection_trigger'}))
      '仅采用普通发送、重新生成、续写和帮我回复。没有可用时机的提示词只保留原文。',
    if (take({'injection_position', 'injection_depth', 'injection_order'}))
      '仅支持列表顺序与对话深度。位置、深度或次序不受支持的提示词只保留原文。',
    if (take({'required_history'}))
      '对话记录始终保留，不受原文开关或生成时机限制。',
    if (take({
      'unknown_document_field', 'unknown_prompt_field',
      'unknown_order_owner_field', 'unknown_order_entry_field',
    }))
      '部分设置 Nyx 不使用，已原样保留。',
    if (take({
      'temperature', 'top_p', 'frequency_penalty', 'presence_penalty',
      'openai_max_tokens', 'top_k', 'min_p', 'repetition_penalty', 'seed',
      'stopping_strings', 'stop', 'new_chat_prompt', 'new_example_chat_prompt',
      'squash_system_messages', 'name',
    }))
      '部分参数已采用兼容值，请检查采样与格式。',
    if (remaining.isNotEmpty)
      '部分提示词无法执行，原文保留；请在原文件修正后重新导入。',
  ];
}
