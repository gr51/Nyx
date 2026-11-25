// 验证角色卡自带的世界书存入资源目录：身份随角色、命名、已存在时不覆盖，以及各类失败。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/character_worldbook_adopter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/character_worldbook.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

List<int> _card({String? bookName, Object? entries}) => utf8.encode(
  jsonEncode({
    'spec': 'chara_card_v3',
    'data': {
      'name': '青禾',
      'character_book': {
        'name': ?bookName,
        'entries':
            entries ??
            [
              {
                'keys': ['森林'],
                'content': '一片测试树林。',
                'enabled': true,
              },
            ],
      },
    },
  }),
);

void main() {
  late MemoryResourceCatalogRepository catalog;
  setUp(() => catalog = MemoryResourceCatalogRepository());

  Future<bool> adopt(List<int> document, {String id = 'import-abc'}) =>
      CharacterWorldbookAdopter(catalog)
          .adopt(characterId: id, characterName: '青禾', cardDocument: document);

  test('世界书的身份由角色决定，名称取自带的，否则以角色命名', () async {
    expect(characterWorldbookId('import-abc'), 'lore-import-abc');
    expect(await adopt(_card()), isTrue);
    final book = catalog.catalog.worldbooks.single;
    expect(book.id, 'lore-import-abc');
    expect(book.name, '青禾 的世界书');
    expect(book.entries.single.content, '一片测试树林。');
    expect(book.entries.single.enabled, isTrue);

    expect(await adopt(_card(bookName: '北城'), id: 'import-def'), isTrue);
    expect(catalog.catalog.worldbooks.last.name, '北城');
  });

  test('测试角色卡自带的世界书可以保存', () async {
    expect(await adopt(cardDocument()), isTrue);
    expect(catalog.catalog.worldbooks.single.entries, hasLength(1));
  });

  test('目录里已有这本书时保持原样，包括之后的修改', () async {
    await adopt(_card());
    final edited = catalog.catalog.worldbooks.single.copyWith(name: '改过');
    await catalog.update(edited);
    final saves = catalog.saves;

    expect(await adopt(_card(bookName: '北城')), isTrue);
    expect(catalog.saves, saves);
    expect(catalog.catalog.worldbooks.single.name, '改过');
  });

  test('读不出世界书、目录不可用或保存失败时返回未保存', () async {
    expect(await adopt(utf8.encode('{"data":{"name":"青禾"}}')), isFalse);
    expect(await adopt(utf8.encode('not json')), isFalse);
    expect(await adopt(_card(), id: '../outside'), isFalse);
    expect(await adopt(_card(), id: ''.padRight(120, 'a')), isFalse);
    expect(catalog.saves, 0);

    catalog.failLoad = true;
    expect(await adopt(_card()), isFalse);
    catalog.failLoad = false;
    catalog.saveFailure = ResourceCatalogIssue.save;
    expect(await adopt(_card()), isFalse);
    expect(catalog.catalog.worldbooks, isEmpty);

    catalog.saveFailure = ResourceCatalogIssue.conflict;
    expect(await adopt(_card()), isFalse);
  });

  test('保存时发现别处已存入这本书算作已保存', () async {
    final racing = _RacingCatalog();
    expect(
      await CharacterWorldbookAdopter(racing).adopt(
        characterId: 'import-abc',
        characterName: '青禾',
        cardDocument: _card(),
      ),
      isTrue,
    );
    expect(racing.catalog.worldbooks.single.name, '先到的');
  });

  test('目录里另有同名身份的其他资源不算这本书', () async {
    catalog.catalog = ResourceCatalogSnapshot(
      revision: 1,
      quickPhrases: const [
        QuickPhrase(
          id: 'lore-import-abc',
          name: '短语',
          actionName: '插入',
          text: '你好',
          revision: 1,
        ),
      ],
    );
    // The catalog refuses a second resource under one identity.
    expect(await adopt(_card()), isFalse);
    expect(catalog.catalog.worldbooks, isEmpty);
  });
}

/// Another import of the same card gets its book in between the check and
/// the save.
class _RacingCatalog extends MemoryResourceCatalogRepository {
  @override
  Future<ResourceCatalogSnapshot> create(CatalogResource resource) async {
    await super.create(
      Worldbook(id: resource.id, name: '先到的', entries: const []),
    );
    return super.create(resource);
  }
}
