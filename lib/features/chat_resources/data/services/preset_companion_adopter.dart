import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';

final class PresetCompanionAdoptionResult {
  const PresetCompanionAdoptionResult({
    required this.adoptedCount,
    required this.skippedCount,
  });

  final int adoptedCount;
  final int skippedCount;
}

final class PresetCompanionAdopter {
  const PresetCompanionAdopter(this._catalog);

  final ResourceCatalogRepository _catalog;

  Future<PresetCompanionAdoptionResult> adoptRegexScripts({
    required String presetId,
    required List<({int index, String document})> companions,
    void Function()? checkCurrent,
  }) async {
    if (!ResourceCatalogLimits.validId(presetId) || companions.length > 256) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    final owner = sha256.convert(utf8.encode(presetId)).toString();
    var catalog = await _catalog.load();
    var adopted = 0;
    var skipped = 0;
    for (final companion in companions) {
      final id = 'preset-regex-$owner-${companion.index}';
      final existing = catalog.resources(ResourceKind.regex)
          .where((resource) => resource.id == id)
          .firstOrNull;
      if (existing != null) {
        skipped++;
        continue;
      }
      try {
        final fields = ResourceCatalogMapper.decodeJson(
          utf8.encode(companion.document),
        );
        if (fields is! Map<String, Object?>) throw const FormatException();
        final decoded = ResourceCatalogMapper.decodeResource(ResourceKind.regex, {
          ...fields,
          'id': id,
          'revision': 0,
          'scriptType': RegexScriptType.preset.name,
        });
        if (decoded is! RegexRule) throw const FormatException();
        ResourceCatalogMapper.validateResource(decoded);
        checkCurrent?.call();
        catalog = checkCurrent == null
            ? await _catalog.create(decoded)
            : await _catalog.addGuarded(
                decoded,
                expectedRevision: catalog.revision,
                checkCurrent: checkCurrent,
              );
        adopted++;
      } on ResourceCatalogException catch (failure) {
        if (failure.issue != ResourceCatalogIssue.conflict) rethrow;
        catalog = await _catalog.load();
        if (catalog.regexRules.any((rule) => rule.id == id)) {
          skipped++;
          continue;
        }
        rethrow;
      } on FormatException {
        skipped++;
      }
    }
    return PresetCompanionAdoptionResult(
      adoptedCount: adopted,
      skippedCount: skipped,
    );
  }
}

Future<void> adoptPresetCompanionRegexScripts(
  ResourceCatalogRepository catalog,
  Iterable<Preset> presets, {
  void Function()? checkCurrent,
}) async {
  final adopter = PresetCompanionAdopter(catalog);
  for (final preset in presets) {
    final companions = preset.sourceArchive?.regexCompanions;
    if (companions == null || companions.isEmpty) continue;
    try {
      await adopter.adoptRegexScripts(
        presetId: preset.id,
        companions: companions,
        checkCurrent: checkCurrent,
      );
    } catch (_) {
      // Preset publication is already complete; companion adoption remains best effort.
    }
  }
}
