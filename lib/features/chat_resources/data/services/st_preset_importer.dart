// 导入有界 ST 原文与可编辑触发条件，并诊断当前实际采用的兼容投影。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import 'st_preset_document.dart';
import 'st_preset_merge.dart';
import 'st_preset_normalizer.dart';
import 'st_preset_projection.dart';

/// Compiles every supported definition and owner order at the format boundary.
Preset importStPreset(
  List<int> bytes, {
  required String name,
  String Function() newId = newOpaqueId,
  String? characterId,
}) {
  if (characterId != null &&
      (characterId.isEmpty ||
          characterId.length > StPresetSource.maxCharacterId)) {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }
  final document = StPresetDocument.read(bytes);
  final compiled = compileStPresetOrders(
    document,
    name: name,
    id: newId(),
    newId: newId,
    selectedOwnerId: characterId,
  );
  return compiled.preset.copyWith(
    stSource: StPresetSource(
      document:
          bytes.length >= 3 &&
              bytes[0] == 0xef &&
              bytes[1] == 0xbb &&
              bytes[2] == 0xbf
          ? '\uFEFF${utf8.decode(bytes)}'
          : utf8.decode(bytes),
      promptIds: compiled.preset.prompts.map((prompt) => prompt.id).toList(),
      characterId: characterId,
      bindingVersion: StPresetBindingVersion.generationModes,
      promptIdentifiers: compiled.identifiers,
    ),
  );
}

/// Checks the effective ST document after edits without exposing prompt text.
List<StPresetUnsupported> diagnoseStPreset(Preset preset) {
  final source = preset.stSource;
  if (source == null) return const [];
  return projectStPreset(
    mergeStPreset(preset).document,
    name: preset.name,
    presetId: () => preset.id,
    characterId: source.characterId,
  ).unsupported;
}
