// 验证嵌入正则身份稳定、源停用状态和重导入不覆盖编辑。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_regex_adopter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test('adopts ordered rules without overriding existing edits', () async {
    final repository = MemoryResourceCatalogRepository();
    final adopter = CharacterRegexAdopter(repository);
    final bytes = utf8.encode(jsonEncode({'data': {'extensions': {'regex_scripts': [
      {'scriptName': '第一条', 'findRegex': '/a/g', 'replaceString': 'b', 'placement': [1]},
      {'scriptName': '第二条', 'findRegex': '/b/g', 'replaceString': 'c', 'placement': [2], 'disabled': true},
    ]}}}));
    Future<bool> adopt() => adopter.adopt(characterId: 'test-card', characterName: '测试', cardDocument: bytes);
    expect(await adopt(), isTrue);
    final rules = repository.catalog.regexRules;
    expect(rules.map((rule) => rule.id), [characterRegexRuleId('test-card', 0), characterRegexRuleId('test-card', 1)]);
    expect(rules.last.enabled, isFalse);
    expect(rules.every((rule) => rule.scriptType == RegexScriptType.scoped), isTrue);
    expect(rules.every((rule) => rule.scriptSource != null), isTrue);
    expect(repository.catalog.defaultPresetId, isNull);
    await repository.update(rules.first.copyWith(name: '本地编辑'));
    expect(await adopt(), isTrue);
    expect(repository.catalog.regexRules.first.name, '本地编辑');
    expect(repository.catalog.regexRules, hasLength(2));
  });
}
