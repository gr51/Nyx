// 检查角色附带世界书与正则的独立收编，任一失败不阻断另一类且可重试。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_resource_adopter.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  for (final worldbookSuccess in [false, true]) {
    for (final regexSuccess in [false, true]) {
      test('世界书 $worldbookSuccess 与正则 $regexSuccess 独立汇总', () async {
        var books = 0;
        var rules = 0;
        final draft = decodeCharacterFile(cardDocument());
        final adopter = CharacterResourceAdopter.withAdopters(
          worldbook: ({required characterId, required characterName, required cardDocument}) async {
            books++;
            expect(characterId, draft.card.id);
            expect(characterName, draft.card.name);
            expect(cardDocument, draft.sourceDocument);
            if (!worldbookSuccess) {
              throw const FormatException();
            }
            return true;
          },
          regex: ({required characterId, required characterName, required cardDocument}) async {
            rules++;
            return regexSuccess;
          },
        );
        final result = await adopter.adopt(draft);
        expect(result.worldbookLost, !worldbookSuccess);
        expect(result.regexLost, !regexSuccess);
        expect(books, 1);
        expect(rules, 1);
      });
    }
  }

  test('没有世界书时不调用收编；正则异常不逃逸', () async {
    final fields = cardFields()..remove('character_book');
    final adopter = CharacterResourceAdopter.withAdopters(
      worldbook: ({required characterId, required characterName, required cardDocument}) async {
        fail('无世界书不应调用');
      },
      regex: ({required characterId, required characterName, required cardDocument}) async {
        throw const FormatException();
      },
    );
    final result = await adopter.adopt(decodeCharacterFile(jsonBytes(fields)));
    expect(result, (worldbookLost: false, regexLost: true));
  });

  test('实际仓储收编两类资源，重复导入保留已有身份和内容', () async {
    final catalog = MemoryResourceCatalogRepository();
    final fields = cardFields();
    fields['extensions'] = {'regex_scripts': [{'findRegex': 'x', 'placement': [2]}]};
    final draft = decodeCharacterFile(jsonBytes({'spec': 'chara_card_v3', 'data': fields}));
    final adopter = CharacterResourceAdopter(catalog);
    expect(await adopter.adopt(draft), (worldbookLost: false, regexLost: false));
    expect(catalog.catalog.worldbooks, hasLength(1));
    expect(catalog.catalog.regexRules, hasLength(1));
    final writes = catalog.saves;
    expect(await adopter.adopt(draft), (worldbookLost: false, regexLost: false));
    expect(catalog.saves, writes);
  });
}
