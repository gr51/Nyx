// 约定预设草稿升级、角色顺序投影、兼容诊断与原文回写校验，不解释归档格式。
import '../models/preset_source_archive.dart';
import '../models/resource_catalog_snapshot.dart';

/// 一次兼容检查的脱离存储结果；顺序所有者只是外部不透明标识。
final class PresetCompatibilityDetails {
  PresetCompatibilityDetails({
    required this.preset,
    required List<String> orderOwners,
    required List<PresetCompatibilityDiagnostic> diagnostics,
  }) : orderOwners = List.unmodifiable(orderOwners),
       diagnostics = List.unmodifiable(diagnostics);

  final Preset preset;
  final List<String> orderOwners;
  final List<PresetCompatibilityDiagnostic> diagnostics;
}

/// 格式实现负责解析及合并；调用不会保存目录或改动会话。
abstract interface class PresetCompatibility {
  /// 将旧绑定升级为可编辑草稿；原文冲突时保留原草稿供继续修正。
  Preset prepareEditorDraft(Preset preset);

  /// 检查整个未保存草稿；按角色检查时只使用该角色或共享顺序。
  PresetCompatibilityDetails inspect(
    Preset preset, {
    bool currentCharacter = false,
    String? characterId,
  });

  /// 将草稿的现有编辑先合并到归档，再选择角色或共享顺序。
  Preset selectCharacter(Preset draft, {required String? characterId});

  /// 无法写回时抛出 ResourceExportException；不输出文件或编码结果。
  void validateArchiveEdits(Preset draft);
}
