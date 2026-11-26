// 回归混合资源仓库只读旧字节、首次编辑升级 v9 及备份恢复时的双来源和身份保真。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_file_store.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import '../services/resource_catalog_migration_fixture.dart';

void main() {
  late Directory directory;
  LocalResourceCatalogRepository open(Directory target) =>
      LocalResourceCatalogRepository(directoryProvider: () async => target);
  File catalogFile(Directory target) => File.fromUri(
    target.uri.resolve(ResourceCatalogFileStore.fileName),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-catalog-v9-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  for (final version in [7, 8]) {
    test('mixed v$version remains read-only until edit, then cold-reads v9', () async {
      final old = syntheticMixedLegacyCatalog(version);
      final originalBytes = utf8.encode(jsonEncode(old));
      final file = catalogFile(directory);
      await file.writeAsBytes(originalBytes, flush: true);
      final initial = await open(directory).load();
      expect(initial.defaultPresetId, 'preset-old');
      expect(initial.presets.single.stSource, isNull);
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
      expect(written['version'], 9);
      expect(written['worldbooks'], old['worldbooks']);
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
      if (version == 8) {
        expect(exportStRegexScript(cold.regexRules.single),
            syntheticMigrationRegexDocument());
      }

      final bundleBytes = ResourceBundleMapper.encode(cold);
      final bundle = jsonDecode(utf8.decode(bundleBytes)) as Map;
      expect(bundle['version'], 1);
      expect(bundle['catalogVersion'], 9);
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
      if (version == 8) {
        expect(exportStRegexScript(regex), {
          ...syntheticMigrationRegexDocument(), 'disabled': true,
        });
      }
      final restoredDocument = jsonDecode(
        utf8.decode(await catalogFile(target).readAsBytes()),
      ) as Map;
      expect(restoredDocument['version'], 9);
    });
  }
}
