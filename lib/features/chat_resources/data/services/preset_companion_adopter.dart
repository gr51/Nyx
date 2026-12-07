// 静态检查预设附带的正则与助手扩展，并以稳定身份收编正则而不改变全局默认。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/resource_compatibility_signals.dart';
import 'st_preset_document.dart';
import 'st_regex_importer.dart';

/// Counts source entries, including disabled or malformed regex entries.
/// Contains no script contents and grants no permission to execute anything.
final class PresetCompanionSummary {
  const PresetCompanionSummary({
    required this.regexScriptCount,
    required this.tavernHelperScriptCount,
    required this.hasTavernHelperVariables,
    required this.hasTavernHelper,
    this.hasFrontendRegexScripts = false,
  });

  final int regexScriptCount;
  final int tavernHelperScriptCount;

  /// Presence of the key, even when its value is null or an empty object.
  final bool hasTavernHelperVariables;
  final bool hasTavernHelper;
  final bool hasFrontendRegexScripts;

  bool get hasRegexScripts => regexScriptCount > 0;

  /// A notice for callers; inspection never enables a compatibility mode.
  bool get requiresCompatibilityMode =>
      hasTavernHelper || hasFrontendRegexScripts;
}

final class PresetCompanionAdoptionResult {
  const PresetCompanionAdoptionResult({
    required this.adoptedCount,
    required this.skippedCount,
  });

  /// Only rules newly persisted by this call count as adopted.
  final int adoptedCount;

  /// Existing identities, invalid entries and entries exceeding capacity.
  final int skippedCount;
}

final class PresetCompanionAdopter {
  const PresetCompanionAdopter(this._catalog);

  final ResourceCatalogRepository _catalog;

  /// Uses the same bounded document validation as preset import. Invalid
  /// documents or extension containers throw [ResourceImportException].
  PresetCompanionSummary inspect(List<int> presetJsonBytes) {
    final extensions = _extensions(presetJsonBytes);
    final regexScripts = _scripts(extensions, 'regex_scripts');
    final rawHelper = extensions['tavern_helper'];
    final Object? helper;
    if (rawHelper is List) {
      final fields = <String, dynamic>{};
      for (final pair in rawHelper) {
        if (pair is! List ||
            pair.length != 2 ||
            pair.first is! String ||
            fields.containsKey(pair.first)) {
          throw const ResourceImportException(ResourceImportIssue.unrecognized);
        }
        fields[pair.first as String] = pair.last;
      }
      helper = fields;
    } else {
      helper = rawHelper;
    }
    if (helper != null && helper is! Map<String, dynamic>) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    final helperFields = helper as Map<String, dynamic>?;
    return PresetCompanionSummary(
      regexScriptCount: regexScripts.length,
      tavernHelperScriptCount: helperFields == null
          ? 0
          : _scripts(helperFields, 'scripts').length,
      hasTavernHelperVariables: helperFields?.containsKey('variables') ?? false,
      hasTavernHelper: helperFields != null,
      hasFrontendRegexScripts: hasFrontendRegex(regexScripts),
    );
  }

  /// Source position belongs to [presetId], regardless of names or script IDs
  /// supplied by the document. Repeating adoption preserves existing edits.
  /// Rules remain unselected; PRESET is a category, not an execution grant.
  ///
  /// Invalid documents and catalog read/write failures propagate. Earlier
  /// successful creates remain persisted, so the same input can be retried
  /// without duplicating them. Malformed individual rules are skipped.
  Future<PresetCompanionAdoptionResult> adoptRegexScripts({
    required String presetId,
    required String presetName,
    required List<int> presetBytes,
    void Function()? checkCurrent,
  }) async {
    if (!ResourceCatalogLimits.validId(presetId)) {
      throw const ResourceCatalogException(ResourceCatalogIssue.invalid);
    }
    final scripts = _scripts(_extensions(presetBytes), 'regex_scripts');
    if (scripts.isEmpty) {
      return const PresetCompanionAdoptionResult(
        adoptedCount: 0,
        skippedCount: 0,
      );
    }

    final owner = sha256.convert(utf8.encode(presetId)).toString();
    var catalog = await _catalog.load();
    var adopted = 0;
    var skipped = 0;
    for (var index = 0; index < scripts.length; index++) {
      final id = 'preset-regex-$owner-$index';
      if (catalog.regexRules.any((rule) => rule.id == id)) {
        skipped++;
        continue;
      }
      try {
        final rule = importStRegexScripts(
          utf8.encode(jsonEncode([scripts[index]])),
          name: '$presetName 的正则 ${index + 1}',
          scriptType: RegexScriptType.preset,
          newId: () => id,
        ).single;
        catalog = checkCurrent == null
            ? await _catalog.create(rule)
            : await _catalog.addGuarded(
                rule,
                expectedRevision: catalog.revision,
                checkCurrent: checkCurrent,
              );
        adopted++;
      } on ResourceImportException {
        skipped++;
      } on ResourceCatalogException catch (failure) {
        if (failure.issue != ResourceCatalogIssue.conflict) rethrow;
        // Another adoption may have created this identity after our load.
        // Reload before deciding, and never overwrite the competing resource.
        catalog = await _catalog.load();
        if (!catalog.regexRules.any((rule) => rule.id == id)) rethrow;
        skipped++;
      }
    }
    return PresetCompanionAdoptionResult(
      adoptedCount: adopted,
      skippedCount: skipped,
    );
  }

  static Map<String, dynamic> _extensions(List<int> bytes) {
    final extensions = StPresetDocument.read(bytes)['extensions'];
    if (extensions == null) return const {};
    if (extensions is! Map<String, dynamic>) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    return extensions;
  }

  static List<dynamic> _scripts(Map<String, dynamic> fields, String key) {
    final scripts = fields[key];
    if (scripts == null) return const [];
    if (scripts is! List) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    return scripts;
  }
}

/// Best effort companion regex adoption shared by every preset import flow.
/// Runs only after the presets themselves are already persisted: failures are
/// swallowed so adoption never turns into a retryable import failure, rolls
/// nothing back, and leaves adopted rules unselected — PRESET is a category,
/// not an execution grant. Append semantics themselves stay untouched.
Future<void> adoptPresetCompanionRegexScripts(
  ResourceCatalogRepository catalog,
  Iterable<Preset> presets, {
  void Function()? checkCurrent,
}) async {
  final adopter = PresetCompanionAdopter(catalog);
  for (final preset in presets) {
    final document = preset.stSource?.document;
    if (document == null) continue;
    try {
      await adopter.adoptRegexScripts(
        presetId: preset.id,
        presetName: preset.name,
        presetBytes: utf8.encode(document),
        checkCurrent: checkCurrent,
      );
    } catch (_) {
      // 资源已保存；附带正则收编失败不回滚，也不变成可重试的导入失败。
    }
  }
}
