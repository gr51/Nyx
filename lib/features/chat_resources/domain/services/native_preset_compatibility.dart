// 从原生顺序组提供编辑和角色选择，普通交互直接消费规范化模型。
import '../models/resource_catalog_snapshot.dart';
import 'preset_compatibility.dart';
import 'preset_order_projection.dart';

final class NativePresetCompatibility implements PresetCompatibility {
  const NativePresetCompatibility();

  @override
  Preset prepareEditorDraft(Preset preset) => preset;

  @override
  PresetCompatibilityDetails inspect(
    Preset preset, {
    bool currentCharacter = false,
    String? characterId,
  }) => PresetCompatibilityDetails(
    preset: currentCharacter
        ? selectCharacter(preset, characterId: characterId)
        : preset,
    orderOwners: [for (final group in preset.promptOrders) ?group.ownerId],
    diagnostics: const [],
  );

  @override
  Preset selectCharacter(Preset draft, {required String? characterId}) =>
      draft.copyWith(
        selectedPromptOrderId: () =>
            presetOrderForOwner(draft, characterId)?.id,
      );

  @override
  void validateArchiveEdits(Preset draft) {}
}
