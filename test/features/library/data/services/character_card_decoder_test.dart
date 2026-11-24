// 验证不同版本角色卡与 PNG 元数据的解码、字段映射及非法输入防护。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  test(
    'extracts V3 from Tavo-style chara metadata and retains the original',
    () {
      final png = cardPng();
      final draft = decodeCharacterFile(png);
      expect(draft.card, isA<CharacterCard>());
      expect(draft.card.name, '测试角色');
      expect(draft.card.format, CharacterCardFormat.v3);
      expect(draft.card.hasLorebook, isTrue);
      expect(draft.card.tags, ['森林', '冒险']);
      expect(draft.card.openingForChat, '你好，我是测试角色。');
      expect(draft.portraitBytes, orderedEquals(png));
      expect(draft.sourceDocument, orderedEquals(cardDocument()));
      expect(decodeCharacterFile(png).card.id, draft.card.id);
    },
  );

  test('maps personality and scenario for all versions and keeps them with portraits', () {
    final fields = {...cardFields(), 'personality': '耐心', 'scenario': '雨夜'};
    for (final version in [1, 2, 3]) {
      final document = jsonBytes(
        version == 1
            ? fields
            : {'spec': 'chara_card_v$version', 'data': fields},
      );
      final card = decodeCharacterDocument(document, id: 'existing-id');
      expect(card.personality, '耐心');
      expect(card.scenario, '雨夜');
      expect(card.withPortraitPath('local.png').personality, '耐心');
      expect(card.withPortraitPath('local.png').scenario, '雨夜');
    }
    expect(decodeCharacterFile(cardDocument()).card.personality, '');
    expect(
      () => decodeCharacterFile(jsonBytes({...fields, 'personality': []})),
      _fails(CharacterImportIssue.invalidCard),
    );
    expect(
      () => decodeCharacterFile(
        jsonBytes({...fields, 'scenario': 'x' * (64 * 1024 + 1)}),
      ),
      _fails(CharacterImportIssue.fileTooLarge),
    );
  });

  test('prefers compressed iTXt ccv3 over legacy chara', () {
    final document = cardDocument(name: '优先角色');
    final png = testPng(
      chunks: [
        ('tEXt', cardText(cardDocument(version: 2))),
        (
          'iTXt',
          [...ascii.encode('ccv3'), 0, 1, 0, 0, 0, ...zlib.encode(document)],
        ),
      ],
    );
    final draft = decodeCharacterFile(png);
    expect(draft.card.name, '优先角色');
    expect(draft.card.format, CharacterCardFormat.v3);
    expect(draft.sourceDocument, orderedEquals(document));
  });

  test('reads JSON V1/V2 and treats paths and URLs as data, not images', () {
    final legacy = jsonBytes({...cardFields(), 'avatar': '../avatar.png'});
    final v1 = decodeCharacterFile(legacy);
    expect(v1.card.format, CharacterCardFormat.v1);
    expect(v1.portraitBytes, isNull);
    expect(v1.sourceDocument, orderedEquals(legacy));
    final v2 = decodeCharacterFile(cardDocument(version: 2));
    expect(v2.card.format, CharacterCardFormat.v2);
    expect(v2.portraitBytes, isNull);
  });

  test('reads an embedded PNG data URI and accepts a UTF-8 BOM', () {
    final portrait = testPng();
    final document = jsonBytes({
      ...cardFields(),
      'avatar': 'data:image/png;base64,${base64Encode(portrait)}',
    });
    final draft = decodeCharacterFile(
      Uint8List.fromList([0xef, 0xbb, 0xbf, ...document]),
    );
    expect(draft.portraitBytes, orderedEquals(portrait));
  });

  test('rejects ordinary, truncated, and corrupt pictures', () {
    expect(
      () => decodeCharacterFile(testPng()),
      _fails(CharacterImportIssue.missingCardMetadata),
    );
    final png = cardPng();
    expect(
      () => decodeCharacterFile(png.sublist(0, png.length - 3)),
      _fails(CharacterImportIssue.invalidPortrait),
    );
    png[32] ^= 1;
    expect(
      () => decodeCharacterFile(png),
      _fails(CharacterImportIssue.invalidPortrait),
    );
  });

  test('rejects missing names, malformed documents, and unsupported input', () {
    expect(
      () => decodeCharacterFile(jsonBytes(cardFields(name: ' '))),
      _fails(CharacterImportIssue.invalidCard),
    );
    expect(
      () => decodeCharacterFile(Uint8List.fromList(utf8.encode('{"name":'))),
      _fails(CharacterImportIssue.invalidCard),
    );
    expect(
      () => decodeCharacterFile(
        jsonBytes({'spec': 'unsupported', 'data': cardFields()}),
      ),
      _fails(CharacterImportIssue.unsupported),
    );
  });

  test('bounds dimensions, the selected file, and inflated metadata', () {
    expect(
      () => decodeCharacterFile(testPng(width: maxPortraitDimension + 1)),
      _fails(CharacterImportIssue.fileTooLarge),
    );
    expect(
      () => decodeCharacterFile(Uint8List(maxCardFileBytes + 1)),
      _fails(CharacterImportIssue.fileTooLarge),
    );
    final text = [
      ...ascii.encode('chara'),
      0,
      1,
      0,
      0,
      0,
      ...zlib.encode(Uint8List(maxCardMetadataBytes + 1)),
    ];
    expect(
      () => decodeCharacterFile(testPng(chunks: [('iTXt', text)])),
      _fails(CharacterImportIssue.fileTooLarge),
    );
  });
}

Matcher _fails(CharacterImportIssue issue) => throwsA(
  isA<CharacterImportException>().having(
    (error) => error.issue,
    'issue',
    issue,
  ),
);
