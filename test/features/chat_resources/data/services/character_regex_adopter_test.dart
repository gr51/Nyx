// 验证嵌入正则身份稳定、源停用状态和重导入不覆盖编辑。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_regex_adopter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test('adopts ordered rules without overriding existing edits', () async {
    final repository = MemoryResourceCatalogRepository();
    final adopter = CharacterRegexAdopter(repository);
    final bytes = utf8.encode(
      jsonEncode({
        'data': {
          'extensions': {
            'regex_scripts': [
              {
                'scriptName': '第一条',
                'findRegex': '/a/g',
                'replaceString': 'b',
                'placement': [1],
              },
              {
                'scriptName': '第二条',
                'findRegex': '/b/g',
                'replaceString': 'c',
                'placement': [2],
                'disabled': true,
              },
            ],
          },
        },
      }),
    );
    Future<bool> adopt() => adopter.adopt(
      characterId: 'test-card',
      characterName: '测试',
      cardDocument: bytes,
    );
    expect(await adopt(), isTrue);
    final rules = repository.catalog.regexRules;
    expect(rules.map((rule) => rule.id), [
      characterRegexRuleId('test-card', 0),
      characterRegexRuleId('test-card', 1),
    ]);
    expect(rules.last.enabled, isFalse);
    expect(
      rules.every((rule) => rule.scriptType == RegexScriptType.scoped),
      isTrue,
    );
    expect(rules.every((rule) => rule.scriptSource != null), isTrue);
    expect(repository.catalog.defaultPresetId, isNull);
    await repository.update(rules.first.copyWith(name: '本地编辑'));
    expect(await adopt(), isTrue);
    expect(repository.catalog.regexRules.first.name, '本地编辑');
    expect(repository.catalog.regexRules, hasLength(2));
  });

  test(
    'stores more than the old per-kind rule limit from one character card',
    () async {
      final repository = _CountingCatalog();
      final adopter = CharacterRegexAdopter(repository);
      final scripts = [
        for (var index = 0; index < 40; index++)
          {
            'scriptName': '规则 $index',
            'findRegex': '/a/g',
            'replaceString': 'b',
            'placement': [2],
          },
      ];

      expect(
        await adopter.adopt(
          characterId: 'large-card',
          characterName: '大卡',
          cardDocument: utf8.encode(
            jsonEncode({
              'data': {
                'extensions': {'regex_scripts': scripts},
              },
            }),
          ),
        ),
        isTrue,
      );
      expect(repository.catalog.regexRules, hasLength(40));
      expect(repository.appendCalls, 1);
      expect(repository.appendSizes, [40]);
    },
  );

  test(
    'reports a conflicting identity while saving the remaining rules',
    () async {
      const characterId = 'card-collision';
      final conflictingId = characterRegexRuleId(characterId, 0)!;
      final repository = _CountingCatalog(
        ResourceCatalogSnapshot(
          revision: 1,
          quickPhrases: [
            QuickPhrase(
              id: conflictingId,
              name: '同身份短语',
              actionName: '插入',
              text: '文本',
              revision: 1,
            ),
          ],
        ),
      );
      final scripts = [
        for (var index = 0; index < 2; index++)
          {
            'scriptName': '规则 $index',
            'findRegex': '/a/g',
            'replaceString': 'b',
            'placement': [2],
          },
      ];

      expect(
        await CharacterRegexAdopter(repository).adopt(
          characterId: characterId,
          characterName: '大卡',
          cardDocument: utf8.encode(
            jsonEncode({
              'data': {
                'extensions': {'regex_scripts': scripts},
              },
            }),
          ),
        ),
        isFalse,
      );
      expect(repository.catalog.regexRules.map((rule) => rule.id), [
        characterRegexRuleId(characterId, 1),
      ]);
      expect(repository.appendCalls, 2);
      expect(repository.appendSizes, [2, 1]);
    },
  );
}

class _CountingCatalog extends MemoryResourceCatalogRepository {
  _CountingCatalog([super.snapshot]);

  int appendCalls = 0;
  final appendSizes = <int>[];

  @override
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) {
    appendCalls++;
    appendSizes.add(drafts.length);
    return super.append(drafts, expectedRevision: expectedRevision);
  }
}
