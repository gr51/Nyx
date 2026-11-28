// 回归 v6–v9 混合目录及备份升级 v10 时的完整来源、角色和身份保真。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_script_compiler.dart';

import 'resource_catalog_migration_fixture.dart';

List<int> _bytes(Object? value) => utf8.encode(jsonEncode(value));

Map<String, dynamic> _document(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

ResourceCatalogSnapshot _withArchive(ResourceCatalogSnapshot old) =>
    ResourceCatalogSnapshot(
      revision: old.revision,
      defaultPresetId: old.defaultPresetId,
      presets: [
        ...old.presets,
        syntheticEditedMigrationPreset().withRevision(old.revision),
      ],
      worldbooks: old.worldbooks,
      regexRules: old.regexRules,
      quickPhrases: old.quickPhrases,
    );

void _expectRegex(RegexRule rule, int originalVersion) {
  expect(rule.pattern, r'/(tower)/g');
  expect(rule.replacement, r'<$1>');
  expect(rule.trimStrings, [' ']);
  expect(rule.scope, RegexScope.displayAndPrompt);
  expect(rule.enabled, isTrue);
  expect(rule.runOnEdit, isTrue);
  expect(rule.literalReplacement, isFalse);
  expect(rule.macroMode, RegexMacroMode.escaped);
  expect([rule.minDepth, rule.maxDepth], [1, 4]);
  if (originalVersion >= 8) {
    expect(rule.placements, [
      RegexPlacement.slashCommand,
      RegexPlacement.userInput,
      RegexPlacement.reasoning,
      RegexPlacement.worldInfo,
      RegexPlacement.aiOutput,
    ]);
    expect(compileRegexScripts([rule]), [rule]);
    expect(rule.scriptPlacements, [
      RegexScriptPlacement.slashCommand,
      RegexScriptPlacement.userInput,
      RegexScriptPlacement.reasoning,
      RegexScriptPlacement.worldInfo,
      RegexScriptPlacement.aiOutput,
    ]);
    expect(rule.scriptType, RegexScriptType.preset);
    expect(rule.scriptSource!.document,
        jsonEncode(syntheticMigrationRegexDocument()));
    expect(rule.scriptSource!.fallbackName, '合成正则来源');
    expect(exportStRegexScript(rule), syntheticMigrationRegexDocument());
  } else {
    expect(rule.placements, [
      RegexPlacement.userInput, RegexPlacement.worldInfo, RegexPlacement.aiOutput,
    ]);
    expect(compileRegexScripts([rule]), [rule]);
    expect(rule.scriptPlacements, [
      RegexScriptPlacement.userInput,
      RegexScriptPlacement.worldInfo,
      RegexScriptPlacement.aiOutput,
    ]);
    expect(rule.scriptType, RegexScriptType.global);
    expect(rule.scriptSource, isNull);
  }
  final archiveOnly = rule.copyWith(scriptPlacements: const []);
  expect(archiveOnly.placements, isEmpty);
  expect(archiveOnly.canExecute, isFalse);
  expect(compileRegexScripts([archiveOnly]), isEmpty);
}

void _expectArchive(Preset preset) {
  final expected = syntheticEditedMigrationPreset();
  expect(preset.stSource!.document, syntheticMigrationPresetSource());
  expect(preset.stSource!.characterId, 'role-a');
  expect(preset.prompts.map((prompt) => prompt.content),
      expected.prompts.map((prompt) => prompt.content));
  expect(preset.newChatPrompt, '本地开场');
  final exported = StPresetExporter.encode(preset);
  expect(exported.take(3), [0xef, 0xbb, 0xbf]);
  expect(utf8.decode(exported), contains(syntheticMigrationLexeme));
  final raw = _document(utf8.encode(syntheticMigrationPresetSource()));
  final merged = _document(exported);
  final prompts = (raw['prompts'] as List).cast<Map<String, dynamic>>();
  prompts.singleWhere((prompt) => prompt['identifier'] == 'external id /?')
      ['content'] = '本地编辑正文';
  final owner = (raw['prompt_order'] as List).first as Map;
  ((owner['order'] as List).cast<Map<String, dynamic>>()
      .singleWhere((entry) => entry['identifier'] == 'main'))['enabled'] = true;
  raw['new_chat_prompt'] = '本地开场';
  // Full comparison also protects the other owners, markers and unknown data.
  expect(merged, raw);
  expect(diagnoseStPreset(preset).map((item) => item.field), containsAll([
    'unknown_marker', 'injection_position',
  ]));
  expect(preset.prompts.any((prompt) => prompt.generationTriggers.modes.isNotEmpty), isTrue);
}

void main() {
  for (final version in [6, 7, 8, 9]) {
    test('mixed catalog v$version migrates exact schemas and writes only v10', () {
      final old = syntheticMixedLegacyCatalog(version);
      final rawPreset = (old['presets'] as List).single as Map;
      final rawRegex = (old['regexRules'] as List).single as Map;
      expect(rawPreset.containsKey('stSource'), version >= 9);
      expect(rawRegex.containsKey('scriptSource'), version >= 8);
      final loaded = ResourceCatalogMapper.decode(_bytes(old));
      expect(loaded.revision, 3);
      expect(loaded.defaultPresetId, 'preset-old');
      expect(loaded.presets.single.stSource?.document,
          version >= 9 ? syntheticLegacyV9PresetSource() : null);
      expect(loaded.presets.single.prompts.first.content, '合成旧正文');
      expect(loaded.presets.single.prompts.first.depth, 2);
      _expectRegex(loaded.regexRules.single, version);

      final combined = _withArchive(loaded);
      final written = ResourceCatalogMapper.encode(combined);
      final document = _document(written);
      expect(document['version'], 11);
      final storedPresets = (document['presets'] as List)
          .cast<Map<String, dynamic>>();
      final oldProjection = {...storedPresets.first};
      expect(oldProjection.remove('contextTokens'), isNull);
      if (version < 9) {
        expect(oldProjection.remove('stSource'), isNull);
      }
      expect(oldProjection, rawPreset);
      expect(storedPresets.last['stSource']['document'],
          syntheticMigrationPresetSource());
      final storedRegex = Map<String, dynamic>.from(
        (document['regexRules'] as List).single as Map,
      );
      if (version < 8) {
        storedRegex
          ..remove('scriptPlacements')
          ..remove('scriptType')
          ..remove('scriptSource');
      } else {
        storedRegex['placements'] = rawRegex['placements'];
      }
      expect(storedRegex, rawRegex);
      final storedBook = (document['worldbooks'] as List).single as Map<String, dynamic>;
      expect(storedBook.containsKey('source'), isTrue);
      expect(storedBook['source'], isNull);
      final storedEntry = (storedBook['entries'] as List).single as Map;
      expect((storedEntry['compatibility'] as Map)['document'], isNull);
      final oldBook = legacyWorldbookProjection(storedBook);
      if (version < 7) {
        final entry = (oldBook['entries'] as List).single as Map;
        expect([entry.remove('sticky'), entry.remove('cooldown'), entry.remove('delay')],
            [null, null, null]);
      }
      expect([oldBook], old['worldbooks']);
      expect(document['quickPhrases'], old['quickPhrases']);
      final restored = ResourceCatalogMapper.decode(written);
      expect(restored.revision, combined.revision);
      expect(restored.defaultPresetId, combined.defaultPresetId);
      expect(restored.presets, combined.presets);
      expect(restored.worldbooks, combined.worldbooks);
      expect(restored.regexRules, combined.regexRules);
      expect(
        migrationQuickPhraseValues(restored.quickPhrases),
        migrationQuickPhraseValues(combined.quickPhrases),
      );
      _expectRegex(restored.regexRules.single, version);
      _expectArchive(restored.presets.last);
      expect(ResourceCatalogMapper.encode(restored), written);
    });

    test('mixed bundle v$version upgrades to v10 and preserves fresh bindings', () {
      final old = syntheticMixedLegacyCatalog(version);
      final oldBundle = {
        'format': ResourceBundleMapper.format,
        'version': 1,
        'catalogVersion': version,
        for (final key in ResourceBundleMapper.resourceKeys)
          key: [
            for (final resource in (old[key] as List).cast<Map<String, Object?>>())
              {...resource, 'revision': 1},
          ],
      };
      final loaded = ResourceBundleMapper.decode(_bytes(oldBundle));
      expect(loaded.defaultPresetId, isNull);
      expect(loaded.presets.single.stSource?.document,
          version >= 9 ? syntheticLegacyV9PresetSource() : null);
      _expectRegex(loaded.regexRules.single, version);

      final combined = _withArchive(loaded);
      final written = ResourceBundleMapper.encode(combined);
      final document = _document(written);
      expect(document['version'], 1);
      expect(document['catalogVersion'], 11);
      final restored = ResourceBundleMapper.decode(written);
      expect(restored.presets, [
        for (final preset in combined.presets) preset.withRevision(1),
      ]);
      expect(restored.worldbooks, combined.worldbooks);
      expect(restored.regexRules, combined.regexRules);
      expect(
        migrationQuickPhraseValues(restored.quickPhrases),
        migrationQuickPhraseValues(combined.quickPhrases),
      );
      _expectRegex(restored.regexRules.single, version);
      _expectArchive(restored.presets.last);

      final drafts = freshBundleDrafts(restored, ResourceCatalogSnapshot());
      expect(drafts.every((resource) => resource.revision == 0), isTrue);
      final copied = drafts.whereType<Preset>().last;
      expect(copied.id, isNot(restored.presets.last.id));
      expect(copied.stSource!.promptIds.toSet().intersection(
          restored.presets.last.stSource!.promptIds.toSet()), isEmpty);
      expect(copied.stSource!.promptIds,
          copied.prompts.map((prompt) => prompt.id));
      _expectArchive(copied);
      final regex = drafts.whereType<RegexRule>().single;
      expect(regex.enabled, isFalse);
      expect(regex.scriptPlacements, restored.regexRules.single.scriptPlacements);
      expect(regex.scriptType, restored.regexRules.single.scriptType);
      expect(regex.scriptSource, restored.regexRules.single.scriptSource);
    });
  }

  test('regex v8 requires new regex keys but rejects preset source keys', () {
    for (final key in ['scriptPlacements', 'scriptType', 'scriptSource']) {
      final old = _document(_bytes(syntheticMixedLegacyCatalog(8)));
      ((old['regexRules'] as List).single as Map).remove(key);
      expect(
        () => ResourceCatalogMapper.decode(_bytes(old)),
        throwsA(isA<ResourceCatalogException>().having(
          (error) => error.issue, 'issue', ResourceCatalogIssue.corrupt,
        )),
      );
    }
    final old = _document(_bytes(syntheticMixedLegacyCatalog(8)));
    ((old['presets'] as List).single as Map)['stSource'] = null;
    expect(
      () => ResourceCatalogMapper.decode(_bytes(old)),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.corrupt,
      )),
    );
  });
}
