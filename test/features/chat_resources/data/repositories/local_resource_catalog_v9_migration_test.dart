// 回归混合资源仓库只读 v7–v9 旧字节、首次编辑升级 v10 及备份恢复时的来源和身份保真。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_file_store.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../services/resource_catalog_migration_fixture.dart';
import '../services/worldbook_migration_fixture.dart';

void main() {
  late Directory directory;
  LocalResourceCatalogRepository open(Directory target) =>
      LocalResourceCatalogRepository(directoryProvider: () async => target);
  File catalogFile(Directory target) => File.fromUri(
    target.uri.resolve(ResourceCatalogFileStore.fileName),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-catalog-v10-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  for (final version in [7, 8, 9]) {
    test('mixed v$version remains read-only until edit, then cold-reads v10', () async {
      final old = syntheticMixedLegacyCatalog(version);
      final originalBytes = utf8.encode(jsonEncode(old));
      final file = catalogFile(directory);
      await file.writeAsBytes(originalBytes, flush: true);
      final initial = await open(directory).load();
      expect(initial.defaultPresetId, 'preset-old');
      expect(initial.presets.single.stSource?.document,
          version >= 9 ? syntheticLegacyV9PresetSource() : null);
      expect(await file.readAsBytes(), originalBytes);
      expect((await open(directory).load()).regexRules, initial.regexRules);
      expect(await file.readAsBytes(), originalBytes);

      final draft = syntheticEditedMigrationPreset();
      final saved = await open(directory).create(draft);
      expect(saved.revision, initial.revision + 1);
      expect(saved.presets.first, initial.presets.single);
      expect(saved.presets.last, draft.withRevision(saved.revision));
      expect(saved.regexRules, initial.regexRules);
      expect(saved.worldbooks, initial.worldbooks);
      expect(
        migrationQuickPhraseValues(saved.quickPhrases),
        migrationQuickPhraseValues(initial.quickPhrases),
      );
      final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
      expect(written['version'], 10);
      expect([
        legacyWorldbookProjection(
          (written['worldbooks'] as List).single as Map<String, dynamic>,
        ),
      ], old['worldbooks']);
      final cold = await open(directory).load();
      expect(cold.defaultPresetId, initial.defaultPresetId);
      expect(cold.presets, saved.presets);
      expect(cold.regexRules, saved.regexRules);
      expect(cold.worldbooks, saved.worldbooks);
      expect(
        migrationQuickPhraseValues(cold.quickPhrases),
        migrationQuickPhraseValues(saved.quickPhrases),
      );
      expect(cold.presets.last.stSource!.document,
          syntheticMigrationPresetSource());
      expect(cold.presets.last.stSource!.characterId, 'role-a');
      expect(StPresetExporter.encode(cold.presets.last),
          StPresetExporter.encode(draft));
      if (version >= 8) {
        expect(exportStRegexScript(cold.regexRules.single),
            syntheticMigrationRegexDocument());
      }

      final bundleBytes = ResourceBundleMapper.encode(cold);
      final bundle = jsonDecode(utf8.decode(bundleBytes)) as Map;
      expect(bundle['version'], 1);
      expect(bundle['catalogVersion'], 10);
      final incoming = ResourceBundleMapper.decode(bundleBytes);
      final copies = freshBundleDrafts(incoming, ResourceCatalogSnapshot());
      final target = await Directory.fromUri(
        directory.uri.resolve('restored/'),
      ).create();
      final appended = await open(target).append(copies, expectedRevision: 0);
      final restored = await open(target).load();
      expect(restored.revision, 1);
      expect(restored.defaultPresetId, isNull);
      expect(restored.presets, appended.presets);
      expect(restored.regexRules, appended.regexRules);
      expect(restored.worldbooks, appended.worldbooks);
      expect(
        migrationQuickPhraseValues(restored.quickPhrases),
        migrationQuickPhraseValues(appended.quickPhrases),
      );
      final archive = restored.presets.last;
      expect(archive.stSource!.document, draft.stSource!.document);
      expect(archive.stSource!.characterId, draft.stSource!.characterId);
      expect(archive.stSource!.promptIds.toSet().intersection(
          draft.stSource!.promptIds.toSet()), isEmpty);
      expect(archive.stSource!.promptIds,
          archive.prompts.map((prompt) => prompt.id));
      expect(StPresetExporter.encode(archive), StPresetExporter.encode(draft));
      final regex = restored.regexRules.single;
      expect(regex.enabled, isFalse);
      expect(regex.scriptPlacements, cold.regexRules.single.scriptPlacements);
      expect(regex.scriptType, cold.regexRules.single.scriptType);
      expect(regex.scriptSource, cold.regexRules.single.scriptSource);
      expect(restored.worldbooks.single.entries.single,
          cold.worldbooks.single.entries.single.copyWith(
            id: restored.worldbooks.single.entries.single.id,
          ));
      if (version >= 8) {
        expect(exportStRegexScript(regex), {
          ...syntheticMigrationRegexDocument(), 'disabled': true,
        });
      }
      final restoredDocument = jsonDecode(
        utf8.decode(await catalogFile(target).readAsBytes()),
      ) as Map;
      expect(restoredDocument['version'], 10);
    });

    test('v$version 首次编辑旧词条及三类原文冷读、备份恢复保真', () async {
      final bytes = utf8.encode(jsonEncode(syntheticMixedLegacyCatalog(version)));
      final file = catalogFile(directory);
      await file.writeAsBytes(bytes, flush: true);
      final old = await open(directory).load();
      expect(await file.readAsBytes(), bytes);
      final oldBook = old.worldbooks.single;
      final edited = oldBook.copyWith(entries: [
        oldBook.entries.single.copyWith(content: '编辑后的旧钟楼'),
      ]);
      await open(directory).update(edited);
      expect((jsonDecode(utf8.decode(await file.readAsBytes())) as Map)['version'], 10);
      final firstCold = await open(directory).load();
      expect(firstCold.worldbooks.single.entries.single.content, '编辑后的旧钟楼');
      expect(firstCold.worldbooks.single.entries.single.sticky, 2);
      expect(firstCold.worldbooks.single.source, isNull);
      expect(firstCold.presets, old.presets);
      expect(firstCold.regexRules, old.regexRules);

      final source = syntheticMigrationWorldbook();
      final preset = syntheticEditedMigrationPreset();
      await open(directory).append([source, preset], expectedRevision: firstCold.revision);
      final cold = await open(directory).load();
      expect(cold.worldbooks.last.source, source.source);
      expect(cold.worldbooks.last.entries, source.entries);
      expect(exportStWorldbookDocument(cold.worldbooks.last),
          syntheticMigrationWorldbookDocument());
      expect(StPresetExporter.encode(cold.presets.last), StPresetExporter.encode(preset));
      if (version >= 8) {
        expect(exportStRegexScript(cold.regexRules.single), syntheticMigrationRegexDocument());
      }

      final incoming = ResourceBundleMapper.decode(ResourceBundleMapper.encode(cold));
      final drafts = freshBundleDrafts(incoming, cold);
      final target = await Directory.fromUri(directory.uri.resolve('all-sources/')).create();
      await open(target).append(drafts, expectedRevision: 0);
      final restored = await open(target).load();
      expect(restored.worldbooks.last.source, source.source);
      expect(restored.worldbooks.last.entries.map((entry) => entry.compatibility),
          source.entries.map((entry) => entry.compatibility));
      expect(exportStWorldbookDocument(restored.worldbooks.last),
          syntheticMigrationWorldbookDocument());
      expect(StPresetExporter.encode(restored.presets.last), StPresetExporter.encode(preset));
      if (version >= 9) {
        expect(StPresetExporter.encode(restored.presets.first),
            utf8.encode(syntheticLegacyV9PresetSource()));
      }
      if (version >= 8) {
        expect(exportStRegexScript(restored.regexRules.single), {
          ...syntheticMigrationRegexDocument(), 'disabled': true,
        });
      }
      expect((jsonDecode(utf8.decode(await catalogFile(target).readAsBytes())) as Map)['version'], 10);
    });
  }
}
