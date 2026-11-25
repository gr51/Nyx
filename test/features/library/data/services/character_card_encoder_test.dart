// 验证导出保留原始卡格式及未知扩展，隔离本地状态并产生安全文件名。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_encoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_depth_prompt.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  for (final version in [2, 3]) {
    test('preserves V$version metadata and unknown nested extensions', () {
      final original = {
        'spec': 'chara_card_v$version',
        'spec_version': '$version.0',
        'future_root': {'enabled': true},
        'data': {
          ...cardFields(),
          'alternate_greetings': ['{{char}}：另一条开场'],
          'group_only_greetings': ['群聊开场'],
          'assets': [
            {'uri': 'https://example.invalid/portrait.png', 'type': 'icon'},
          ],
          'extensions': {
            'unknown_field': {
              'nested': [null, false, 2, '作者原文'],
            },
            'regex_scripts': [
              {'findRegex': '/hello/g', 'replaceString': '{{char}}'},
            ],
          },
        },
      };
      final draft = decodeCharacterFile(jsonBytes(original));
      final result = encodeCharacterCardExport(
        draft.card.withPortraitPath('/data/user/0/app.nyx.nyx/portrait.png'),
        sourceDocument: draft.sourceDocument,
      );
      expect(jsonDecode(utf8.decode(result.bytes)), original);
      expect(result.suggestedName, '测试角色.json');
      expect(decodeCharacterFile(result.bytes).card.name, '测试角色');
    });
  }

  test('exports PNG metadata as JSON without copying the image', () {
    final draft = decodeCharacterFile(cardPng());
    final result = encodeCharacterCardExport(
      draft.card,
      sourceDocument: draft.sourceDocument,
    );
    expect(
      jsonDecode(utf8.decode(result.bytes)),
      jsonDecode(utf8.decode(cardDocument())),
    );
  });

  test('retains V1 shape and creator comments', () {
    final original = {...cardFields(), 'creatorcomment': '原始作者说明'};
    final draft = decodeCharacterFile(jsonBytes(original));
    final result = encodeCharacterCardExport(
      draft.card,
      sourceDocument: draft.sourceDocument,
    );
    expect(jsonDecode(utf8.decode(result.bytes)), original);
  });

  test('removes private fields without mutating the preserved source', () {
    final original = {
      'spec': 'chara_card_v3',
      'spec_version': '3.0',
      'chat': 'private-session',
      'modelConnection': {'apiKey': 'private-key'},
      'portraitPath': '/data/user/0/app.nyx.nyx/private.png',
      'data': {
        ...cardFields(),
        'avatar': r'C:\Users\private\portrait.png',
        'extensions': {
          'fav': true,
          'unknown': {'author': '保留', 'local_path': '/storage/private/file'},
          'asset': {'uri': 'content://private/document/one'},
          'dsh_tavern': {
            'stage': {
              'skinChoice': 'private-skin',
              'switches': {'private-switch': true},
              'author_setting': true,
            },
          },
        },
      },
    };
    final source = jsonBytes(original);
    final draft = decodeCharacterFile(source);
    final result = encodeCharacterCardExport(
      draft.card,
      sourceDocument: draft.sourceDocument,
    );
    final text = utf8.decode(result.bytes);
    for (final private in [
      'private-session',
      'private-key',
      '/data/',
      r'C:\Users',
      '/storage/',
      'content://',
      'private-skin',
      'private-switch',
    ]) {
      expect(text, isNot(contains(private)));
    }
    final output = jsonDecode(text) as Map<String, dynamic>;
    expect(output['data']['extensions']['unknown'], {'author': '保留'});
    expect(output['data']['extensions']['dsh_tavern']['stage'], {
      'author_setting': true,
    });
    expect(jsonDecode(utf8.decode(source)), original);
  });

  test(
    'preserves authored prose and regex syntax instead of treating it as paths',
    () {
      final original = {
        ...cardFields(),
        'description': r'故事发生在 C:\fiction\castle，文字提到 /data/fiction。',
        'extensions': {
          'notes': r'\*以星号开头，不是本地文件。',
          'regex_scripts': [
            {'findRegex': r'\d+\s+', 'replaceString': r'\$1'},
          ],
          'future': {r'\author-key': r'C:\fiction\chapter'},
        },
      };
      final draft = decodeCharacterFile(jsonBytes(original));
      final result = encodeCharacterCardExport(
        draft.card,
        sourceDocument: draft.sourceDocument,
      );
      expect(jsonDecode(utf8.decode(result.bytes)), original);
    },
  );

  test('stops encoding when indentation would exceed the byte budget', () {
    Object nested = List.filled(100000, 'x');
    for (var level = 0; level < 80; level++) {
      nested = {'layer': nested};
    }
    final draft = decodeCharacterFile(
      jsonBytes({
        ...cardFields(),
        'extensions': {'nested': nested},
      }),
    );
    expect(draft.sourceDocument.length, lessThan(maxCardDocumentBytes));
    expect(
      () => encodeCharacterCardExport(
        draft.card,
        sourceDocument: draft.sourceDocument,
      ),
      throwsA(
        isA<CharacterExportException>().having(
          (e) => e.issue,
          'issue',
          CharacterExportIssue.tooLarge,
        ),
      ),
    );
  });

  test('built-in fallback exports only card fields as V2', () {
    const card = CharacterCard(
      id: 'private-id',
      name: '测试',
      description: '描述',
      tags: ['标签'],
      openingMessage: '{{char}}：你好',
      personality: '性格',
      scenario: '场景',
      systemPrompt: '{{original}}',
      postHistoryInstructions: '后置',
      messageExample: '<START>',
      alternateGreetings: ['另一个开场'],
      depthPrompt: CharacterDepthPrompt(prompt: '深度', role: PromptRole.user),
      creatorNotes: '作者说明',
      creator: '作者',
      characterVersion: '1.2',
      portraitPath: '/data/user/0/app.nyx.nyx/private.png',
    );
    final result = encodeCharacterCardExport(card);
    final text = utf8.decode(result.bytes);
    final restored = decodeCharacterFile(result.bytes).card;
    expect(restored.format, CharacterCardFormat.v2);
    expect(restored.openingMessage, card.openingMessage);
    expect(restored.systemPrompt, card.systemPrompt);
    expect(restored.depthPrompt, card.depthPrompt);
    expect(restored.creatorNotes, card.creatorNotes);
    expect(restored.alternateGreetings, card.alternateGreetings);
    expect(text, isNot(contains('private-id')));
    expect(text, isNot(contains('/data/')));
  });

  test('missing imported source is not silently exported lossily', () {
    expect(
      () => encodeCharacterCardExport(decodeCharacterFile(cardDocument()).card),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.missingSource,
        ),
      ),
    );
  });

  test('invalid source fails rather than falling back to displayed fields', () {
    expect(
      () => encodeCharacterCardExport(
        builtInCharacters.first,
        sourceDocument: jsonBytes({'spec': 'chara_card_v3', 'data': []}),
      ),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.invalidCard,
        ),
      ),
    );
  });

  for (final (name, expected) in [
    ('../bad:card?', '_bad_card_.json'),
    ('CON', 'character.json'),
    ('...', 'character.json'),
    ('中文角色', '中文角色.json'),
  ]) {
    test('sanitizes suggested filename for $name', () {
      final draft = decodeCharacterFile(cardDocument(name: name));
      final result = encodeCharacterCardExport(
        draft.card,
        sourceDocument: draft.sourceDocument,
      );
      expect(result.suggestedName, expected);
    });
  }
}
