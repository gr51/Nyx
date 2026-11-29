// 验证不同版本角色卡与 PNG 元数据的解码、字段映射及非法输入防护。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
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
      expect(draft.card.openingMessage, '你好，我是{{char}}。');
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

  test('matches card keywords whatever their letter case', () {
    final preferred = cardDocument(name: '优先角色');
    final png = testPng(
      chunks: [
        ('tEXt', cardText(cardDocument(version: 2), keyword: 'Chara')),
        ('tEXt', cardText(preferred, keyword: 'CCv3')),
      ],
    );
    expect(decodeCharacterFile(png).card.name, '优先角色');
    final legacy = testPng(
      chunks: [('tEXt', cardText(cardDocument(version: 2), keyword: 'CHARA'))],
    );
    expect(decodeCharacterFile(legacy).card.format, CharacterCardFormat.v2);
  });

  test('selects runtime protocol from explicit Tavern metadata, not HTML', () {
    final htmlOnly = decodeCharacterFile(
      jsonBytes({...cardFields(), 'first_mes': '<html><body>简单卡</body></html>'}),
    ).card;
    expect(htmlOnly.hasEmbeddedScripts, isTrue);
    expect(htmlOnly.runtimeProtocol, CharacterCardRuntimeProtocol.nyxNative);

    final depthPromptOnly = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {'depth_prompt': {'prompt': '注释'}},
      }),
    ).card;
    expect(
      depthPromptOnly.runtimeProtocol,
      CharacterCardRuntimeProtocol.nyxNative,
    );

    final helperCard = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {'tavern_helper': {'variables': {}}},
      }),
    ).card;
    expect(
      helperCard.runtimeProtocol,
      CharacterCardRuntimeProtocol.tavernCompatibility,
    );

    final apiCard = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {
          'regex_scripts': [
            {'replaceString': 'const messages = getChatMessages(-1);'},
          ],
        },
      }),
    ).card;
    expect(
      apiCard.runtimeProtocol,
      CharacterCardRuntimeProtocol.tavernCompatibility,
    );

    final ordinaryRegexCard = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {
          'regex_scripts': [
            {'replaceString': 'const greeting = "hello";'},
          ],
        },
      }),
    ).card;
    expect(
      ordinaryRegexCard.runtimeProtocol,
      CharacterCardRuntimeProtocol.nyxNative,
    );
  });

  test('maps prompt overrides, examples, greetings and the depth note', () {
    final card = decodeCharacterFile(
      jsonBytes({
        'spec': 'chara_card_v2',
        'data': {
          ...cardFields(),
          'system_prompt': '{{original}} 保持简短。',
          'post_history_instructions': '只写一段。',
          'mes_example': '<START>\n{{char}}: 示例。',
          'alternate_greetings': ['第二种开场。', null, ' ', 7, '', '第三种开场。'],
          'creator_notes': '适合慢节奏对话。',
          'creator': ' 合成作者 ',
          'character_version': 1.2,
          'extensions': {
            'depth_prompt': {'prompt': '记住雨还在下。', 'depth': 2, 'role': 'user'},
          },
        },
      }),
    ).card;
    expect(card.systemPrompt, '{{original}} 保持简短。');
    expect(card.postHistoryInstructions, '只写一段。');
    expect(card.messageExample, '<START>\n{{char}}: 示例。');
    expect(card.alternateGreetings, ['第二种开场。', '', '第三种开场。']);
    expect(card.creatorNotes, '适合慢节奏对话。');
    expect(card.creator, '合成作者');
    expect(card.characterVersion, '1.2');
    expect(
      card.depthPrompt,
      const CharacterDepthPrompt(
        prompt: '记住雨还在下。',
        depth: 2,
        role: PromptRole.user,
      ),
    );
    final moved = card.withPortraitPath('local.png');
    expect(moved.alternateGreetings, card.alternateGreetings);
    expect(moved.depthPrompt, card.depthPrompt);
    expect(moved.withSource(TestCharacterSource.test).systemPrompt, isNotEmpty);
  });

  test('tolerates absent, null and mistyped optional prompt fields', () {
    final plain = decodeCharacterFile(cardDocument()).card;
    expect(plain.systemPrompt, isEmpty);
    expect(plain.alternateGreetings, isEmpty);
    expect(plain.depthPrompt, isNull);
    final loose = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'system_prompt': null,
        'post_history_instructions': 3,
        'mes_example': ['示例'],
        'alternate_greetings': '只有一条备选开场。',
        'creator_notes': null,
        'creatorcomment': '旧版备注。',
        'creator': {'name': '作者'},
        'extensions': {
          'depth_prompt': {'prompt': '提示', 'depth': '7', 'role': 'narrator'},
        },
      }),
    ).card;
    expect(loose.systemPrompt, isEmpty);
    expect(loose.postHistoryInstructions, isEmpty);
    expect(loose.messageExample, isEmpty);
    expect(loose.alternateGreetings, ['只有一条备选开场。']);
    expect(loose.creatorNotes, '旧版备注。');
    expect(loose.creator, isEmpty);
    expect(loose.depthPrompt!.depth, 7);
    expect(loose.depthPrompt!.role, PromptRole.system);

    CharacterDepthPrompt? note(Object? value) => decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {'depth_prompt': value},
      }),
    ).card.depthPrompt;
    expect(note({'prompt': ' ', 'depth': 1}), isNull);
    expect(note('提示'), isNull);
    expect(note({'prompt': '提示'})!.depth, CharacterDepthPrompt.defaultDepth);
    expect(note({'prompt': '提示', 'depth': -3})!.depth, 0);
    expect(
      note({'prompt': '提示', 'depth': 1e9})!.depth,
      CharacterDepthPrompt.maxDepth,
    );
  });

  test('bounds prompt fields and alternate greetings', () {
    for (final key in ['system_prompt', 'mes_example', 'creator_notes']) {
      expect(
        () => decodeCharacterFile(
          jsonBytes({...cardFields(), key: 'x' * (64 * 1024 + 1)}),
        ),
        _fails(CharacterImportIssue.fileTooLarge),
        reason: key,
      );
    }
    expect(
      () => decodeCharacterFile(
        jsonBytes({
          ...cardFields(),
          'alternate_greetings': List.filled(129, '开场'),
        }),
      ),
      _fails(CharacterImportIssue.fileTooLarge),
    );
    expect(
      () => decodeCharacterFile(
        jsonBytes({
          ...cardFields(),
          'alternate_greetings': List.filled(9, 'x' * (60 * 1024)),
        }),
      ),
      _fails(CharacterImportIssue.fileTooLarge),
    );
    expect(
      decodeCharacterFile(
        jsonBytes({
          ...cardFields(),
          'alternate_greetings': List.filled(128, '开场'),
        }),
      ).card.alternateGreetings,
      hasLength(128),
    );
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
