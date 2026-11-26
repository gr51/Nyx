// 复用原文增量回写与角色投影切换预设上下文，保留已编辑内容和稳定条目身份。
import 'dart:convert';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/st_preset_source.dart';
import 'st_preset_document.dart';
import 'st_preset_exporter.dart';
import 'st_preset_fields.dart';
import 'st_preset_projection.dart';

/// Selects this owner's order, then shared defaults, never another owner.
/// This is a detached view: it does not write the catalog or a conversation.
/// Passing null selects shared defaults even if the editor last viewed a role.
Preset selectStPresetCharacter(
  Preset preset, {
  required String? characterId,
  String Function() newId = newOpaqueId,
}) {
  final source = preset.stSource;
  if (source == null || source.characterId == characterId) return preset;
  if (characterId != null &&
      (characterId.isEmpty || characterId.length > StPresetSource.maxCharacterId)) {
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }

  // Commit existing projection edits into an in-memory archival document
  // before changing owners; re-importing the original would lose those edits.
  final baseline = StPresetDocument.baseline(source);
  final bytes = StPresetExporter.encode(preset);
  final root = StPresetDocument.read(bytes);
  final projected = projectStPreset(
    root,
    name: preset.name,
    presetId: () => preset.id,
    newId: newId,
    characterId: characterId,
  );
  final idsByIdentifier = <String, String>{
    for (final prompt in preset.prompts)
      (baseline.identifiers[prompt.id] ??
          stPresetIdentifiers[prompt.slot] ?? prompt.id): prompt.id,
  };
  final occupied = <String>{
    ...source.promptIds,
    for (final prompt in preset.prompts) prompt.id,
  };
  final used = <String>{};
  String fresh() {
    for (var attempt = 0; attempt < 32; attempt++) {
      final id = newId();
      if (ResourceCatalogLimits.validId(id) &&
          !occupied.contains(id) && used.add(id)) {
        return id;
      }
    }
    throw const ResourceImportException(ResourceImportIssue.unrecognized);
  }

  final prompts = <PresetPrompt>[];
  for (final prompt in projected.preset.prompts) {
    final identifier = projected.identifiers[prompt.id] ??
        stPresetIdentifiers[prompt.slot];
    final oldId = idsByIdentifier[identifier];
    final String id;
    if (oldId != null && used.add(oldId)) {
      id = oldId;
    } else if (!occupied.contains(prompt.id) && used.add(prompt.id)) {
      id = prompt.id;
    } else {
      id = fresh();
    }
    prompts.add(prompt.copyWith(id: id));
  }
  return projected.preset.copyWith(
    name: preset.name,
    revision: preset.revision,
    contextTokens: () => preset.contextTokens,
    prompts: prompts,
    stSource: StPresetSource(
      document: bytes.length >= 3 &&
              bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf
          ? '${String.fromCharCode(0xfeff)}${utf8.decode(bytes)}'
          : utf8.decode(bytes),
      promptIds: prompts.map((prompt) => prompt.id).toList(),
      characterId: characterId,
    ),
  );
}

/// Owner IDs are opaque UI choices, not a heuristic mapping to Nyx characters.
/// The current character must be passed explicitly to selectStPresetCharacter.
List<String> stPresetOrderOwners(Preset preset) {
  final source = preset.stSource;
  if (source == null) return const [];
  final root = StPresetDocument.readDocument(source);
  return List.unmodifiable([
    for (final owner in (root['prompt_order'] as List?) ?? const [])
      '${(owner as Map)['character_id']}',
  ]);
}
