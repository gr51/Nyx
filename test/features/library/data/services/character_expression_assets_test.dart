// 验证表情声明解析、nyxcard 打包往返与离线素材解包。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_expression_assets.dart';
import 'package:nyx/features/library/data/services/character_offline_assets.dart';
import 'package:nyx/features/library/data/services/nyxcard_package_codec.dart';

import '../../../../support/character_card_fixture.dart';

Map<String, Object?> _nyxCardDocument() => {
  'format': 'nyxcard',
  'version': 1,
  'card': {
    'name': '表情测试',
    'description': '带表情立绘',
    'first_mes': '你好',
  },
  'assets': [
    {
      'type': 'emotion',
      'name': 'joy',
      'ext': 'png',
      'uri': 'embeded://nyx-expressions/joy.png',
    },
    {
      'type': 'expression',
      'name': '害羞',
      'ext': 'png',
      'uri': 'embeded://nyx-expressions/embarrassment.png',
    },
    {
      'type': 'icon',
      'name': 'main',
      'ext': 'png',
      'uri': 'embeded://assets/icon/main.png',
    },
  ],
};

void main() {
  test('非表情声明不会被当成表情', () {
    final sprites = characterExpressionSpritesOf(_nyxCardDocument());
    expect(sprites, {
      'joy': 'nyx-expressions/joy.png',
      'embarrassment': 'nyx-expressions/embarrassment.png',
    });
  });

  test('V3 卡的 data.assets 同样识别', () {
    final sprites = characterExpressionSpritesOf({
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'data': {
        'name': 'V3',
        'assets': [
          {
            'type': 'emotion',
            'name': 'sadness',
            'uri': 'embeded://assets/emotion/sad.png',
          },
        ],
      },
    });
    expect(sprites, {'sadness': 'assets/emotion/sad.png'});
  });

  test('nyxcard 导出再导入保留表情图片与映射', () async {
    final source = jsonBytes(_nyxCardDocument());
    final card = decodeCharacterDocument(source, id: 'import-test');
    expect(card.expressionSprites.keys, containsAll(['joy', 'embarrassment']));

    final png = testPng();
    final exported = await encodeNyxCardPackageExport(
      card,
      sourceDocument: source,
      portraitBytes: null,
      offlineAssets: {
        'nyx-expressions/joy.png': png,
        'nyx-expressions/embarrassment.png': png,
        'assets/icon/main.png': png,
      },
    );
    final archive = CharacterArchiveReader(exported.bytes);
    final document = archive.readFile('card.json')!;
    final decoded = decodeCharacterDocument(document, id: card.id);
    final draft = decodeNyxCardPackage(
      archive: archive,
      sourceDocument: document,
      card: decoded,
    );
    expect(draft.card.expressionSprites, card.expressionSprites);
    expect(draft.offlineAssets.keys, contains('nyx-expressions/joy.png'));
    expect(
      isUsableCharacterOfflineAsset(
        'nyx-expressions/joy.png',
        draft.offlineAssets['nyx-expressions/joy.png']!,
      ),
      isTrue,
    );
  });

  test('写入与删除表情声明保持其他字段不变', () {
    final source = jsonBytes(_nyxCardDocument());
    final added = editCharacterExpressionDeclaration(
      source,
      label: 'sadness',
      path: 'nyx-expressions/sadness.png',
    );
    final parsed = jsonDecode(utf8.decode(added.bytes)) as Map<String, dynamic>;
    expect(characterExpressionSpritesOf(parsed), containsPair(
      'sadness',
      'nyx-expressions/sadness.png',
    ));
    expect(added.removedPaths, isEmpty);

    final removed = editCharacterExpressionDeclaration(
      added.bytes,
      label: 'joy',
      path: null,
    );
    expect(removed.removedPaths, {'nyx-expressions/joy.png'});
    final finalDoc = jsonDecode(utf8.decode(removed.bytes)) as Map<String, dynamic>;
    expect(characterExpressionSpritesOf(finalDoc).containsKey('joy'), isFalse);
    expect((finalDoc['card'] as Map)['name'], '表情测试');
  });
}
