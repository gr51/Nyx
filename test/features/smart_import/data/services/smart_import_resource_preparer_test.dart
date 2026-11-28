// 检查资源预检沿用同名追加、重建身份、容量限制和默认选择保护。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_resource_preparer.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  test('同名仍追加，预览记录目录修订，不修改已有对象', () {
    final current = ResourceCatalogSnapshot(revision: 3, regexRules: [
      RegexRule(id: 'old', name: '同名', pattern: 'x', replacement: '', revision: 3),
    ]);
    final parsed = parseSmartImport(jsonBytes({'scriptName': '同名', 'findRegex': 'x'}),
        fileName: '规则.json');
    final ready = prepareSmartImportResources(parsed, current);
    expect(ready.expectedRevision, 3);
    expect(ready.resources.single.name, '同名');
    expect(ready.resources.single.id, isNot('old'));
    expect(ready.resources.single.revision, 0);
    expect(current.regexRules, hasLength(1));
  });

  test('整包重建所有身份并停用正则，旧目录与默认选择不变', () {
    final preset = parseSmartImport(jsonBytes({'prompts': []}), fileName: '预设.json')
        .resources.single as Preset;
    final current = ResourceCatalogSnapshot(revision: 2,
      defaultPresetId: preset.id, presets: [preset.withRevision(2)]);
    final source = ResourceCatalogSnapshot(revision: 1, presets: [preset.withRevision(1)], regexRules: [
      RegexRule(id: 'regex', name: '规则', pattern: 'x', replacement: '', revision: 1),
    ]);
    final parsed = parseSmartImport(ResourceBundleMapper.encode(source), fileName: '包.json');
    final ready = prepareSmartImportResources(parsed, current);
    expect(ready.bundle, isNull);
    expect(ready.resources.whereType<Preset>().single.id, isNot(preset.id));
    expect(ready.resources.whereType<Preset>().single.prompts.single.id,
        isNot(preset.prompts.single.id));
    expect(ready.resources.whereType<RegexRule>().single.enabled, false);
    expect(current.defaultPresetId, preset.id);
  });

  test('超容量预检失败且旧快照不发生变化', () {
    final current = ResourceCatalogSnapshot(revision: 1, quickPhrases: [
      for (var i = 0; i < 128; i++)
        QuickPhrase(id: 'q$i', name: '问候', actionName: '问候', text: '你好', revision: 1),
    ]);
    final parsed = parseSmartImport(jsonBytes({
      'format': 'nyx.quick-phrases', 'version': 1,
      'phrases': [{'name': '问候', 'actionName': '问候', 'text': '你好'}],
    }), fileName: '短语.json');
    expect(() => prepareSmartImportResources(parsed, current),
        throwsA(isA<ResourceCatalogException>().having(
            (e) => e.issue, 'issue', ResourceCatalogIssue.tooLarge)));
    expect(current.revision, 1);
    expect(current.quickPhrases, hasLength(128));
  });
}
