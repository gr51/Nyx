// 将预设静态诊断和角色顺序映射为简短交互状态，不写共享目录或会话。
import 'package:flutter/foundation.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../../domain/services/preset_compatibility.dart';

/// 将原文回写校验失败映射为编辑页提示，编码与合并仍由格式用例负责。
String? validatePresetArchiveEdits(
  Preset draft, {
  required PresetCompatibility compatibility,
}) {
  try {
    compatibility.validateArchiveEdits(draft);
    return null;
  } on ResourceExportException catch (error) {
    return error.issue == ResourceExportIssue.tooLarge
        ? '预设超出文件限制，请减少提示词或缩短正文。'
        : '改动与原始预设文档冲突。请撤销冲突的恢复、删除或排序操作后重试。';
  }
}

final class PresetCompatibilityViewModel extends ChangeNotifier {
  PresetCompatibilityViewModel(
    Preset preset, {
    required this.compatibility,
    this.currentCharacter = false,
    this.characterId,
  }) {
    update(preset);
  }

  final PresetCompatibility compatibility;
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
  bool get imported => _preset?.sourceArchive != null;
  int get selectedOrder => _owners.indexOf(
    _preset?.selectedPromptOrderId ?? _preset?.defaultPromptOrderId,
  );
  bool get canSelectOrder => !currentCharacter && _owners.length > 1;

  void update(Preset preset) {
    try {
      final details = compatibility.inspect(
        preset,
        currentCharacter: currentCharacter,
        characterId: characterId,
      );
      final contextual = details.preset;
      final selected =
          contextual.selectedPromptOrderId ?? contextual.defaultPromptOrderId;
      final fields = details.diagnostics.map((item) => item.field).toSet();
      _preset = contextual;
      _owners = List.unmodifiable([
        for (final group in contextual.promptOrders) group.id,
      ]);
      _messages = _compatibilityMessages(
        fields,
        currentCharacter: currentCharacter,
      );
      _orderLabel = selected == null ? null : orderChoiceLabel(selected);
      _error = null;
    } catch (error) {
      _preset = null;
      _owners = const [];
      _messages = const [];
      _orderLabel = null;
      _error = switch (error) {
        ResourceImportException(issue: ResourceImportIssue.tooLarge) ||
        ResourceExportException(
          issue: ResourceExportIssue.tooLarge,
        ) => '预设超出限制，请精简原文件后重新导入。',
        ResourceExportException() when currentCharacter =>
          '此预设的编辑与原始预设文档冲突。请改选预设，或在工坊修正。',
        ResourceExportException() => '当前编辑无法写回原始预设文档；可放弃冲突的修改。',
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
      final next = draft.copyWith(selectedPromptOrderId: () => _owners[index]);
      update(next);
      return _error == null ? next : null;
    } catch (_) {
      _error = '无法切换顺序，当前编辑已保留；请撤销冲突修改后重试。';
      notifyListeners();
      return null;
    }
  }

  String orderChoiceLabel(String? orderId) {
    final preset = _preset;
    final group = preset?.promptOrders
        .where((order) => order.id == orderId)
        .firstOrNull;
    if (group == null) return '提示词顺序';
    if (currentCharacter &&
        group.ownerId == characterId &&
        characterId != null) {
      return '当前角色顺序';
    }
    if (group.id == preset?.defaultPromptOrderId) return '默认顺序';
    return '顺序 ${_owners.indexOf(group.id) + 1}';
  }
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
    if (take({'openai_max_context'})) '原文件的上下文上限无效，未采用；请修正后重新导入。',
    if (take({'prompt_order_missing', 'prompt_order_unmatched'}))
      currentCharacter
          ? '当前角色没有可用的提示词顺序。可改选预设，或在工坊设置共享顺序。'
          : '未找到匹配的提示词顺序。可在工坊选择原文顺序或设置共享顺序。',
    if (take({'injection_trigger'})) '仅采用普通发送、重新生成、续写和帮我回复。没有可用时机的提示词只保留原文。',
    if (take({'injection_position', 'injection_depth', 'injection_order'}))
      '仅支持列表顺序与对话深度。位置、深度或次序不受支持的提示词只保留原文。',
    if (take({'required_history'})) '对话记录始终保留，不受原文开关或生成时机限制。',
    // 未映射的外部字段已静默原样保留，无需向用户展示易引起困惑的提示。
    if (take({
      'unknown_document_field',
      'unknown_prompt_field',
      'unknown_order_owner_field',
      'unknown_order_entry_field',
    }))
      ...const [],
    if (take({
      'temperature',
      'top_p',
      'frequency_penalty',
      'presence_penalty',
      'openai_max_tokens',
      'top_k',
      'min_p',
      'repetition_penalty',
      'seed',
      'stopping_strings',
      'stop',
      'new_chat_prompt',
      'new_example_chat_prompt',
      'squash_system_messages',
      'name',
    }))
      '部分参数已采用兼容值，请检查采样与格式。',
    if (remaining.isNotEmpty) '部分提示词无法执行，原文保留；请在原文件修正后重新导入。',
  ];
}
