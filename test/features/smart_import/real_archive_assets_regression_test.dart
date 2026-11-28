// 只读验证外部真实资产的分类、解码和伴生资源，不将第三方内容复制到仓库。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/preset_companion_adopter.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_detector.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';

import '../../support/character_card_fixture.dart';
import '../../support/memory_resource_catalog_repository.dart';

const _archive = r'E:\Project\yetan-learning-archive\角色卡 及 正则 插件 世界书';
const _samples = <String, SmartImportKind>{
  '微信图片_20261127173942_137_17.png': SmartImportKind.character,
  '微信图片_20261127180237_144_17.png': SmartImportKind.character,
  '我承诺，讨厌角色只骂角色，和嘉米的猫没有任何关系.png': SmartImportKind.character,
  '点赞.png': SmartImportKind.character,
  'pjsk_1126.json': SmartImportKind.character,
  '预设-Mur 鹿 鹿 6月7日.json': SmartImportKind.preset,
  '预设_v1.0_男性向版.json': SmartImportKind.preset,
  '预设-MieMie-Hub-1.0.1.json': SmartImportKind.tavernHelperScript,
  'TSE_Ver2.0.1.json': SmartImportKind.tavernHelperScript,
  '酒馆助手脚本-数据库本体（手动更新）.json': SmartImportKind.tavernHelperScript,
  '正则（三合一版）.json': SmartImportKind.regex,
  '插件.txt': SmartImportKind.unknown,
};

const _cardCounts = {
  '微信图片_20261127173942_137_17.png': (38, 1),
  '微信图片_20261127180237_144_17.png': (215, 4),
  '我承诺，讨厌角色只骂角色，和嘉米的猫没有任何关系.png': (86, 28),
  '点赞.png': (71, 6),
  'pjsk_1126.json': (542, 11),
};

void main() {
  for (final sample in _samples.entries) {
    final file = File('$_archive/${sample.key}');
    test('真实资产 ${sample.key}', () async {
      final bytes = await file.readAsBytes();
      expect(detectSmartImport(bytes).kind, sample.value);
      if (sample.value == SmartImportKind.unknown) {
        expect(
          RegExp(r'https://github\.com/').allMatches(utf8.decode(bytes)),
          hasLength(8),
        );
        expect(
          () => parseSmartImport(bytes, fileName: sample.key),
          throwsA(
            isA<SmartImportException>().having(
              (e) => e.issue,
              'issue',
              SmartImportIssue.unsupported,
            ),
          ),
        );
        return;
      }
      final preview = parseSmartImport(bytes, fileName: sample.key);
      expect(preview.kind, sample.value);
      final repository = MemoryResourceCatalogRepository();
      if (sample.value == SmartImportKind.character) {
        expect(preview.canImport, isTrue);
        final draft = decodeCharacterFile(bytes);
        expect(
          sha256.convert(preview.characterDraft!.sourceDocument),
          sha256.convert(draft.sourceDocument),
        );
        final expected = _cardCounts[sample.key]!;
        expect((
          preview.embeddedWorldbookEntries,
          preview.embeddedRegexCount,
        ), expected);
        expect(
          draft.card.hasEmbeddedScripts,
          isTrue,
          reason: '真实卡片存在助手扩展或前端正则，需给出兼容模式建议',
        );
        expect(preview.requiresCompatibilityMode, isTrue);
        final result = await CharacterResourceAdopter(repository).adopt(draft);
        expect(result, (worldbookLost: false, regexLost: false));
        final stored = _roundTrip(repository.catalog);
        expect(stored.worldbooks.single.entries, hasLength(expected.$1));
        expect(stored.regexRules, hasLength(expected.$2));
        expect(stored.regexRules.map((rule) => rule.id), [
          for (var i = 0; i < expected.$2; i++)
            characterRegexRuleId(draft.card.id, i),
        ]);
        expect(
          stored.regexRules.map((rule) => rule.scriptType),
          everyElement(RegexScriptType.scoped),
        );
        expect(stored.defaultPresetId, isNull);
      } else if (sample.value == SmartImportKind.preset) {
        expect(preview.canImport, isTrue);
        final preset = preview.resources.single as Preset;
        expect(
          preset.prompts,
          hasLength(sample.key.startsWith('预设-Mur') ? 85 : 86),
        );
        final adopter = PresetCompanionAdopter(repository);
        final summary = adopter.inspect(bytes);
        expect(
          summary.regexScriptCount,
          sample.key.startsWith('预设-Mur') ? 7 : 6,
        );
        expect(summary.requiresCompatibilityMode, isTrue);
        expect(preview.requiresCompatibilityMode, isTrue);
        await repository.create(preset);
        final result = await adopter.adoptRegexScripts(
          presetId: preset.id,
          presetName: preset.name,
          presetBytes: bytes,
        );
        expect(result.adoptedCount, summary.regexScriptCount);
        expect(result.skippedCount, 0);
        final stored = _roundTrip(repository.catalog);
        expect(stored.regexRules, hasLength(summary.regexScriptCount));
        expect(
          stored.regexRules.map((rule) => rule.scriptType),
          everyElement(RegexScriptType.preset),
        );
        expect(stored.defaultPresetId, isNull);
        expect(
          sha256.convert(StPresetExporter.encode(stored.presets.single)),
          sha256.convert(bytes),
        );
      } else if (sample.value == SmartImportKind.regex) {
        expect(preview.canImport, isTrue);
        expect(preview.resources.cast<RegexRule>(), hasLength(4));
        expect(
          preview.resources.cast<RegexRule>().every((rule) => !rule.enabled),
          isTrue,
        );
        expect(preview.requiresCompatibilityMode, isTrue);
        await repository.append(preview.resources, expectedRevision: 0);
        expect(_roundTrip(repository.catalog).regexRules, hasLength(4));
      } else {
        expect(preview.canImport, isFalse);
        expect(preview.resources, isEmpty);
        expect(preview.requiresCompatibilityMode, isTrue);
      }
    }, skip: file.existsSync() ? false : '外部只读资产不存在；CI 使用本文件的合成样本');
  }

  test('合成角色卡区分普通数据与 HTML 正则', () {
    final plain = decodeCharacterFile(cardDocument());
    expect(plain.card.hasEmbeddedScripts, isFalse);
    expect(
      parseSmartImport(
        cardDocument(),
        fileName: 'plain.json',
      ).requiresCompatibilityMode,
      isFalse,
    );
    final marked = decodeCharacterFile(
      jsonBytes({
        'spec': 'chara_card_v3',
        'data': {
          ...cardFields(),
          'extensions': {
            'regex_scripts': [_regex(replacement: '<script>run()</script>')],
          },
        },
      }),
    );
    expect(marked.card.hasEmbeddedScripts, isTrue);
  });

  test('合成预设识别助手键值对，并收编正则但不改变默认设置', () async {
    final bytes = jsonBytes({
      'prompts': [],
      'extensions': {
        'regex_scripts': [_regex()],
        'tavern_helper': [
          [
            'scripts',
            [
              {'name': 'archived only'},
            ],
          ],
          [
            'variables',
            {'synthetic': 1},
          ],
        ],
      },
    });
    final repository = MemoryResourceCatalogRepository();
    final adopter = PresetCompanionAdopter(repository);
    final summary = adopter.inspect(bytes);
    expect(summary.regexScriptCount, 1);
    expect(summary.tavernHelperScriptCount, 1);
    expect(summary.hasTavernHelperVariables, isTrue);
    expect(summary.requiresCompatibilityMode, isTrue);
    final preview = parseSmartImport(bytes, fileName: 'synthetic-preset.json');
    expect(preview.requiresCompatibilityMode, isTrue);
    expect(detectSmartImport(bytes).kind, SmartImportKind.preset);
    final preset = preview.resources.single as Preset;
    final result = await adopter.adoptRegexScripts(
      presetId: preset.id,
      presetName: preset.name,
      presetBytes: bytes,
    );
    expect(result.adoptedCount, 1);
    expect(result.skippedCount, 0);
    expect(
      repository.catalog.regexRules.single.scriptType,
      RegexScriptType.preset,
    );
    expect(repository.catalog.defaultPresetId, isNull);
  });

  test('合成大脚本带 BOM 且文件名像预设时也只识别并提示兼容', () {
    final document = jsonBytes({
      'type': 'script',
      'name': '合成扩展',
      'content': ' ' * (5 * 1024 * 1024),
      'export_with': {},
      'prompts': [],
    });
    final bytes = Uint8List(document.length + 3)
      ..setAll(0, const [0xef, 0xbb, 0xbf])
      ..setAll(3, document);
    expect(detectSmartImport(bytes).kind, SmartImportKind.tavernHelperScript);
    final preview = parseSmartImport(bytes, fileName: '预设-合成.json');
    expect(preview.kind, SmartImportKind.tavernHelperScript);
    expect(preview.requiresCompatibilityMode, isTrue);
    expect(preview.canImport, isFalse);
    expect(preview.resources, isEmpty);
  });
}

ResourceCatalogSnapshot _roundTrip(ResourceCatalogSnapshot catalog) =>
    ResourceCatalogMapper.decode(ResourceCatalogMapper.encode(catalog));

Map<String, Object?> _regex({String replacement = 'synthetic'}) => {
  'scriptName': 'synthetic-regex',
  'findRegex': '/test/g',
  'replaceString': replacement,
  'placement': [2],
};
