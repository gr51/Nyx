// 复用酒馆原文合并、角色投影与编码检查，向领域兼容用例提供脱离存储的草稿。
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import '../../domain/repositories/resource_export_repository.dart';
import '../../domain/services/preset_compatibility.dart';
import 'st_preset_context.dart';
import 'st_preset_exporter.dart';
import 'st_preset_importer.dart';

final class StPresetCompatibility implements PresetCompatibility {
  const StPresetCompatibility();

  @override
  Preset prepareEditorDraft(Preset preset) {
    final source = preset.stSource;
    if (source == null ||
        source.bindingVersion == StPresetBindingVersion.generationModes) {
      return preset;
    }
    try {
      return selectCharacter(preset, characterId: source.characterId);
    } on ResourceImportException {
      return preset;
    } on ResourceExportException {
      return preset;
    }
  }

  @override
  PresetCompatibilityDetails inspect(
    Preset preset, {
    bool currentCharacter = false,
    String? characterId,
  }) {
    final contextual = currentCharacter
        ? selectCharacter(preset, characterId: characterId)
        : preset;
    return PresetCompatibilityDetails(
      preset: contextual,
      orderOwners: stPresetOrderOwners(contextual),
      diagnostics: diagnoseStPreset(contextual),
    );
  }

  @override
  Preset selectCharacter(Preset draft, {required String? characterId}) =>
      selectStPresetCharacter(draft, characterId: characterId);

  @override
  void validateArchiveEdits(Preset draft) {
    if (draft.stSource != null) StPresetExporter.encode(draft);
  }
}
