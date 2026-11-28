// 检查导入器分发、预览规模和错误分类，确保不静默截断超量正则。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  test('预设、世界书、正则与短语预览含名称和规模，正则默认停用', () {
    final preset = parseSmartImport(jsonBytes({'prompts': [
      {'identifier': 'main', 'content': '测试提示', 'role': 'system'},
    ]}), fileName: '预设.json');
    expect(preset.items.single.name, '预设');
    expect(preset.items.single.count, (preset.resources.single as Preset).prompts.length);
    expect(preset.items.single.resourceKind, ResourceKind.preset);
    final book = parseSmartImport(jsonBytes({'entries': {
      '0': {'key': ['树林'], 'content': '测试正文'},
    }}), fileName: '世界书.png');
    expect(book.kind, SmartImportKind.worldbook);
    expect(book.items.single.count, 1);
    final regex = parseSmartImport(jsonBytes([
      {'scriptName': '一', 'findRegex': 'x', 'placement': [2]},
      {'scriptName': '二', 'findRegex': 'y', 'placement': [2]},
    ]), fileName: '正则.json');
    expect(regex.items.map((item) => item.name), ['一', '二']);
    expect(regex.resources.cast<RegexRule>().every((rule) => !rule.enabled), true);
    final phrases = parseSmartImport(QuickPhraseCodec.encode([
      const QuickPhrase(id: 'q', name: '问候', actionName: '问候', text: '你好'),
    ]), fileName: '短语.json');
    expect(phrases.items.single.count, 1);
    expect(phrases.resources.single.kind, ResourceKind.quickPhrase);
    expect(phrases.resources.single.id, isNot('q'));
  });

  test('角色预览统计内嵌世界书与正则且不解析执行资源', () {
    final fields = cardFields();
    fields['extensions'] = {'regex_scripts': [
      {'findRegex': 'x'}, {'findRegex': 'y'},
    ]};
    final preview = parseSmartImport(jsonBytes({
      'spec': 'chara_card_v3', 'data': fields,
    }), fileName: '角色.json');
    expect(preview.embeddedWorldbookEntries, 1);
    expect(preview.embeddedRegexCount, 2);
    expect(preview.resources, isEmpty);
    expect(preview.characterDraft, isNotNull);
  });

  test('资源包保留待重建的快照，空包不进入保存', () {
    final preview = parseSmartImport(ResourceBundleMapper.encode(ResourceCatalogSnapshot(
      revision: 1,
      quickPhrases: [const QuickPhrase(id: 'q', name: '问候', actionName: '问候', text: '你好', revision: 1)],
    )), fileName: '包.json');
    expect(preview.bundle, isNotNull);
    expect(preview.items.single.name, '问候');
    expect(preview.resources, isEmpty);
    expect(() => parseSmartImport(ResourceBundleMapper.encode(ResourceCatalogSnapshot()),
        fileName: '空包.json'), throwsA(isA<ResourceImportException>()));
  });

  test('识别之后由目标导入器报告失败，不回退成另一种资源', () {
    expect(() => parseSmartImport(jsonBytes({
      'spec': 'chara_card_v9', 'entries': {},
    }), fileName: '角色.json'), throwsA(isA<CharacterImportException>().having(
        (e) => e.issue, 'issue', CharacterImportIssue.unsupported)));
    expect(() => parseSmartImport(jsonBytes({'findRegex': ''}), fileName: '正则.json'),
        throwsA(isA<ResourceImportException>().having(
            (e) => e.issue, 'issue', ResourceImportIssue.unrecognized)));
    expect(() => parseSmartImport(jsonBytes(List.generate(ResourceCatalogLimits.resourcesPerKind + 1,
        (_) => {'findRegex': 'x'})), fileName: '正则.json'),
        throwsA(isA<ResourceImportException>().having(
            (e) => e.issue, 'issue', ResourceImportIssue.tooLarge)));
    expect(() => parseSmartImport(jsonBytes({
      'format': QuickPhraseCodec.format, 'version': 1,
      'phrases': [{'name': '命令', 'actionName': '命令', 'text': '/run'}],
    }), fileName: '短语.json'), throwsA(isA<QuickPhraseExchangeException>().having(
        (e) => e.issue, 'issue', QuickPhraseExchangeIssue.unsafe)));
  });

  test('BOM 资源可解析，显示文件名有界且不会出现在调试输出', () {
    final bytes = Uint8List.fromList([
      0xef, 0xbb, 0xbf, ...jsonBytes({'prompts': []}),
    ]);
    final preview = parseSmartImport(bytes, fileName: '${List.filled(200, '文').join()}\n.json');
    expect(StPresetExporter.encode(preview.resources.single as Preset), bytes);
    expect(preview.fileName.length, lessThanOrEqualTo(96));
    expect(preview.toString(), contains('<redacted>'));
    expect(preview.toString(), isNot(contains('文')));
  });
}
