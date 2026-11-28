// 验证 v9 双存格式的严格键集合、全部旧版迁移及归档绑定损坏拒绝。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

import 'st_preset_fixture.dart';

Map<String, dynamic> _stored(Preset preset) =>
    jsonDecode(jsonEncode(PresetMapper.encode(preset))) as Map<String, dynamic>;

Map<String, dynamic> _catalog(Preset preset) => jsonDecode(utf8.decode(
  ResourceCatalogMapper.encode(ResourceCatalogSnapshot(revision: 1, presets: [preset.withRevision(1)])),
)) as Map<String, dynamic>;

void main() {
  test('catalog versions 1 through 9 are read-only and always write v10', () {
    for (var version = 1; version <= 9; version++) {
      final document = _catalog(newPresetDraft(id: 'old', name: '合成旧版'));
      document['version'] = version;
      if (version < 3) {
        document['presets'] = [
          {'id': 'old', 'name': '合成旧版', 'revision': 1, 'systemPrompt': '旧版正文'},
        ];
      } else if (version < 9) {
        ((document['presets'] as List).single as Map)
          ..remove('stSource')
          ..remove('contextTokens');
        for (final prompt in ((document['presets'] as List).single as Map)['prompts'] as List) {
          (prompt as Map).remove('generationTriggers');
        }
      } else {
        ((document['presets'] as List).single as Map).remove('contextTokens');
        for (final prompt in ((document['presets'] as List).single as Map)['prompts'] as List) {
          (prompt as Map).remove('generationTriggers');
        }
      }
      if (version == 1) {
        document['plugins'] = document.remove('quickPhrases');
      }
      final restored = ResourceCatalogMapper.decode(utf8.encode(jsonEncode(document)));
      expect(restored.presets.single.stSource, isNull, reason: 'v$version');
      expect(checkPreset(restored.presets.single), isNull);
      final written = jsonDecode(utf8.decode(ResourceCatalogMapper.encode(restored))) as Map;
      expect(written['version'], 11);
      final preset = (written['presets'] as List).single as Map;
      expect(preset.containsKey('stSource'), isTrue);
      expect(preset['stSource'], isNull);
    }
  });

  test('old and new versions each require their exact preset keys', () {
    final preset = importSyntheticStPreset();
    final old = _stored(preset)
      ..remove('stSource')
      ..remove('contextTokens');
    expect(() => PresetMapper.decodeV7(old), throwsFormatException);
    for (final prompt in old['prompts'] as List) {
      (prompt as Map).remove('generationTriggers');
    }
    expect(PresetMapper.decodeV7(old).stSource, isNull);
    expect(() => PresetMapper.decode(old), throwsFormatException);
    expect(() => PresetMapper.decodeV7(_stored(preset)), throwsFormatException);
    final v7WithSource = _catalog(preset)..['version'] = 7;
    expect(() => ResourceCatalogMapper.decode(utf8.encode(jsonEncode(v7WithSource))), throwsA(isA<ResourceCatalogException>()));
    final v8WithSource = _catalog(preset)..['version'] = 8;
    expect(() => ResourceCatalogMapper.decode(utf8.encode(jsonEncode(v8WithSource))), throwsA(isA<ResourceCatalogException>()));
    final latestWithoutSource = _catalog(preset);
    ((latestWithoutSource['presets'] as List).single as Map).remove('stSource');
    expect(() => ResourceCatalogMapper.decode(utf8.encode(jsonEncode(latestWithoutSource))), throwsA(isA<ResourceCatalogException>()));
  });

  test('source exact keys and primitive types are enforced', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    expect((_stored(preset)['stSource'] as Map).keys.toSet(), {'document', 'promptIds', 'characterId', 'bindingVersion'});
    final changes = <void Function(Map<String, dynamic>)>[
      (source) => source['extra'] = true,
      (source) => source.remove('characterId'),
      (source) => source['document'] = {},
      (source) => source['promptIds'] = ['a', 1],
      (source) => source['characterId'] = 7,
    ];
    for (final change in changes) {
      final stored = _stored(preset);
      change(stored['stSource'] as Map<String, dynamic>);
      expect(() => PresetMapper.decode(stored), throwsFormatException);
    }
  });

  test('malformed archive and invalid or mismatched bindings are invalid', () {
    final preset = importSyntheticStPreset(characterId: 'role-a');
    final changes = <void Function(Map<String, dynamic>)>[
      (source) => source['document'] = '{',
      (source) => source['document'] = '{"prompts":[],"prompts":[]}',
      (source) => source['promptIds'] = [],
      (source) => source['promptIds'] = ['a', 'a', 'b', 'c'],
      (source) => source['promptIds'] = ['invalid / id', 'a', 'b', 'c'],
      (source) => source['characterId'] = '',
      (source) => source['characterId'] = ''.padRight(StPresetSource.maxCharacterId + 1, 'x'),
    ];
    for (final change in changes) {
      final stored = _stored(preset);
      change(stored['stSource'] as Map<String, dynamic>);
      expect(() => PresetMapper.decode(stored), throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.invalid,
      )));
    }
    final tooMany = _stored(preset);
    (tooMany['stSource'] as Map)['promptIds'] = List.generate(257, (i) => 'p$i');
    expect(() => PresetMapper.decode(tooMany), throwsA(isA<ResourceCatalogException>().having(
      (error) => error.issue, 'issue', ResourceCatalogIssue.tooLarge,
    )));
    final wide = preset.copyWith(stSource: StPresetSource(
      document: jsonEncode({'prompts': [], 'unknown': List.filled(4, ''.padRight(200000, '界'))}),
      promptIds: const ['history'],
    ));
    expect(() => PresetMapper.encode(wide), throwsA(isA<ResourceCatalogException>().having(
      (error) => error.issue, 'issue', ResourceCatalogIssue.tooLarge,
    )));
  });

  test('baseline identity allocation skips all reserved archived identifiers', () {
    final document = <String, dynamic>{'prompts': [
      for (var i = 1; i <= 40; i++) {'identifier': 'archived-$i', 'marker': true},
      {'identifier': 'external / text', 'content': '合成'},
    ]};
    final preset = importSyntheticStPreset(document: document);
    final restored = PresetMapper.decode(_stored(preset));
    expect(restored, preset);
    expect(jsonDecode(utf8.decode(StPresetExporter.encode(restored))), document);
  });
}
