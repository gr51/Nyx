// 回归 v10 世界书与 v8 正则、v9 预设共同存储、差量导出及严格历史版本边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_resource_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_drafts.dart';

import 'resource_catalog_migration_fixture.dart';
import 'worldbook_migration_fixture.dart';

List<int> _bytes(Object? value) => utf8.encode(jsonEncode(value));
Map<String, dynamic> _json(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;

Matcher _issue(ResourceCatalogIssue issue) => throwsA(
  isA<ResourceCatalogException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  for (final version in [8, 9]) {
    test('固定键 v$version 仅接受对应世界书和预设版本', () {
      final original = _bytes(syntheticMixedLegacyCatalog(version));
      final loaded = ResourceCatalogMapper.decode(original);
      expect(loaded.worldbooks.single.source, isNull);
      expect(loaded.worldbooks.single.entries.single.compatibility,
          const WorldbookEntryCompatibility.none());
      for (final entryField in [false, true]) {
        final wrong = _json(original);
        final book = (wrong['worldbooks'] as List).single as Map;
        if (entryField) {
          ((book['entries'] as List).single as Map)['compatibility'] = null;
        } else {
          book['source'] = null;
        }
        expect(() => ResourceCatalogMapper.decode(_bytes(wrong)),
            _issue(ResourceCatalogIssue.corrupt));
      }
      if (version == 9) {
        final wrong = _json(original);
        ((wrong['presets'] as List).single as Map).remove('stSource');
        expect(() => ResourceCatalogMapper.decode(_bytes(wrong)),
            _issue(ResourceCatalogIssue.corrupt));
      }
      final v10 = _json(ResourceCatalogMapper.encode(loaded));
      expect(v10['version'], 11);
      for (final entryField in [false, true]) {
        final wrong = _json(_bytes(v10));
        final book = (wrong['worldbooks'] as List).single as Map;
        if (entryField) {
          ((book['entries'] as List).single as Map).remove('compatibility');
        } else {
          book.remove('source');
        }
        expect(() => ResourceCatalogMapper.decode(_bytes(wrong)),
            _issue(ResourceCatalogIssue.corrupt));
      }
    });
  }

  for (final array in [false, true]) {
    test('v10 三类原文经备份、重建身份和局部编辑保留未知值 array=$array', () {
      final old = ResourceCatalogMapper.decode(_bytes(syntheticMixedLegacyCatalog(9)));
      final source = syntheticMigrationWorldbook(array: array);
      final catalog = ResourceCatalogSnapshot(
        revision: 3,
        presets: old.presets,
        regexRules: old.regexRules,
        worldbooks: [source.withRevision(3)],
      );
      final bundle = ResourceBundleMapper.encode(catalog);
      expect(_json(bundle)['version'], 1);
      expect(_json(bundle)['catalogVersion'], 11);
      final cold = ResourceBundleMapper.decode(bundle);
      expect(cold.worldbooks.single.source, source.source);
      expect(cold.worldbooks.single.entries, source.entries);
      expect(_json(exportStResource(cold.regexRules.single)),
          syntheticMigrationRegexDocument());
      expect(utf8.encode(cold.presets.single.stSource!.document),
          utf8.encode(syntheticLegacyV9PresetSource()));
      expect(StPresetExporter.encode(cold.presets.single),
          utf8.encode(syntheticLegacyV9PresetSource()));
      expect(_json(exportStResource(cold.worldbooks.single)),
          syntheticMigrationWorldbookDocument(array: array));

      final drafts = freshBundleDrafts(cold, catalog);
      final book = drafts.whereType<Worldbook>().single;
      expect(book.id, isNot(source.id));
      expect(book.source, source.source);
      expect(book.entries.map((entry) => entry.compatibility),
          source.entries.map((entry) => entry.compatibility));
      expect(book.entries.map((entry) => entry.id).toSet()
          .intersection(source.entries.map((entry) => entry.id).toSet()), isEmpty);
      expect(exportStWorldbookDocument(book),
          syntheticMigrationWorldbookDocument(array: array));
      final preset = drafts.whereType<Preset>().single;
      expect(preset.stSource!.promptIds, preset.prompts.map((prompt) => prompt.id));
      expect(preset.stSource!.promptIds.toSet()
          .intersection(cold.presets.single.stSource!.promptIds.toSet()), isEmpty);
      expect(StPresetExporter.encode(preset), utf8.encode(syntheticLegacyV9PresetSource()));
      expect(_json(exportStResource(drafts.whereType<RegexRule>().single)), {
        ...syntheticMigrationRegexDocument(), 'disabled': true,
      });

      final edited = book.copyWith(entries: [
        book.entries.first.copyWith(content: '仅编辑正文'),
        ...book.entries.skip(1),
      ]);
      final expected = syntheticMigrationWorldbookDocument(array: array);
      final entries = (expected['data'] as Map)['entries'];
      final first = array ? (entries as List).first as Map : (entries as Map)['0'] as Map;
      first['content'] = '仅编辑正文';
      expect(_json(exportStResource(edited)), expected);
      final duplicate = duplicateResourceDraft(edited) as Worldbook;
      expect(duplicate.source, edited.source);
      expect(duplicate.entries.map((entry) => entry.compatibility),
          edited.entries.map((entry) => entry.compatibility));
      (expected['data'] as Map)['name'] = duplicate.name;
      expect(exportStWorldbookDocument(duplicate), expected);

      final duplicatePreset = duplicateResourceDraft(preset) as Preset;
      expect(duplicatePreset.stSource!.promptIds.toSet()
          .intersection(preset.stSource!.promptIds.toSet()), isEmpty);
      expect(StPresetExporter.encode(duplicatePreset),
          utf8.encode(syntheticLegacyV9PresetSource()));
      final editedPreset = preset.copyWith(prompts: [
        preset.prompts.first.copyWith(content: '仅改预设正文'),
        ...preset.prompts.skip(1),
      ]);
      final expectedPreset = _json(utf8.encode(syntheticLegacyV9PresetSource()));
      ((expectedPreset['prompts'] as List).first as Map)['content'] = '仅改预设正文';
      final exportedPreset = StPresetExporter.encode(editedPreset);
      expect(exportedPreset.take(3), [0xef, 0xbb, 0xbf]);
      expect(_json(exportedPreset), expectedPreset);
      final regex = cold.regexRules.single.copyWith(replacement: '仅改替换文本');
      expect(_json(exportStResource(regex)), {
        ...syntheticMigrationRegexDocument(), 'replaceString': '仅改替换文本',
      });
    });
  }

  test('目录拒绝未来 v12，bundle 仅接受 v6–v11 且外壳仍为 v1', () {
    final old = syntheticMixedLegacyCatalog(9);
    expect(() => ResourceCatalogMapper.decode(_bytes({...old, 'version': 12})),
        _issue(ResourceCatalogIssue.unsupported));
    final current = ResourceCatalogMapper.decode(_bytes(old));
    final bundle = _json(ResourceBundleMapper.encode(current));
    for (final version in [5, 12]) {
      expect(() => ResourceBundleMapper.decode(_bytes({...bundle, 'catalogVersion': version})),
          _issue(ResourceCatalogIssue.unsupported));
    }
    expect(() => ResourceBundleMapper.decode(_bytes({...bundle, 'version': 2})),
        _issue(ResourceCatalogIssue.unsupported));
  });
}
