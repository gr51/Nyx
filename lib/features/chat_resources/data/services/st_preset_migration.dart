// 将历史单顺序预设的现有编辑先写回，再升级为完整原生顺序模型。
import 'dart:convert';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/st_preset_source.dart';
import 'st_preset_document.dart';
import 'st_preset_exporter.dart';
import 'st_preset_fields.dart';
import 'st_preset_normalizer.dart';

Preset migrateStPresetOrders(Preset preset) {
  final source = preset.stSource;
  if (source == null || source.promptIdentifiers != null) return preset;
  final baseline = StPresetDocument.baseline(source);
  final bindings = <String, String?>{
    ...baseline.identifiers,
    for (final prompt in preset.prompts)
      prompt.id:
          baseline.identifiers[prompt.id] ??
          stPresetIdentifiers[prompt.slot] ??
          prompt.id,
  };
  final bytes = StPresetExporter.encode(preset);
  final compiled = compileStPresetOrders(
    StPresetDocument.read(bytes),
    name: preset.name,
    id: preset.id,
    promptIdentifiers: bindings,
    selectedOwnerId: source.characterId,
  );
  return compiled.preset.copyWith(
    revision: preset.revision,
    stSource: StPresetSource(
      document:
          bytes.length >= 3 &&
              bytes[0] == 0xef &&
              bytes[1] == 0xbb &&
              bytes[2] == 0xbf
          ? '\uFEFF${utf8.decode(bytes)}'
          : utf8.decode(bytes),
      promptIds: source.promptIds,
      characterId: source.characterId,
      bindingVersion: source.bindingVersion,
      promptIdentifiers: {...bindings, ...compiled.identifiers},
    ),
  );
}
