// 验证本地角色仓库的文件保存、重载、头像保留与重复导入处理。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/data/services/character_organization_mapper.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  late Directory organizationDirectory;
  late LocalCharacterRepository organizationRepository;

  setUp(() async {
    organizationDirectory = await Directory.systemTemp.createTemp(
      'nyx-organization-',
    );
    organizationRepository = LocalCharacterRepository(
      documentsDirectory: () async => organizationDirectory,
    );
  });

  tearDown(() async => organizationDirectory.delete(recursive: true));

  test('created card reactivation preserves every field, original bytes and portrait', () async {
    final card = _createdCard();
    await organizationRepository.saveCard(card);
    final directory = Directory.fromUri(
      organizationDirectory.uri.resolve('characters-v1/${card.id}/'),
    );
    final document = File.fromUri(directory.uri.resolve('card.json'));
    final raw = jsonDecode(await document.readAsString()) as Map<String, dynamic>;
    raw['data']['extensions'] = {
      ...raw['data']['extensions'] as Map<String, dynamic>,
      'custom': {'nested': [1, '保留', true]},
      'tavern_helper': {'variables': {'score': 42}},
    };
    final snapshot = jsonBytes(raw);
    await document.writeAsBytes(snapshot);
    final portrait = File.fromUri(directory.uri.resolve('portrait.png'));
    await portrait.writeAsBytes(testPng());
    await organizationRepository.updateOrganization(card.id, isFavorite: true, tags: ['自建']);
    await organizationRepository.deleteImported(card.id);
    expect(await organizationRepository.loadImported(), isEmpty);
    final deletedDocument = await document.readAsBytes();
    final marker = File.fromUri(directory.uri.resolve('library-removal.json'));
    expect(await marker.readAsString(), '1');
    await expectLater(
      organizationRepository.saveCard(card),
      throwsA(isA<CharacterSaveException>().having((e) => e.issue, 'issue', CharacterSaveIssue.conflict)),
    );

    final reopened = LocalCharacterRepository(documentsDirectory: () async => organizationDirectory);
    final restored = await reopened.restoreCard(card.id, snapshot);
    expect(restored.added, isTrue);
    expect(restored.card.id, card.id);
    expect(sameEditableCharacter(restored.card, card), isTrue);
    expect((await reopened.loadImported()).single.id, card.id);
    expect(await document.readAsBytes(), deletedDocument);
    expect(await portrait.readAsBytes(), testPng());
    expect(restored.card.portraitPath, portrait.path);
    expect(await marker.readAsString(), '0');
    expect((await reopened.loadOrganization())[card.id]!.tags, ['自建']);
    expect((await reopened.loadOrganization())[card.id]!.isFavorite, isTrue);

    final retry = await reopened.restoreCard(card.id, snapshot);
    expect(retry.added, isFalse);
    expect(sameEditableCharacter(retry.card, card), isTrue);
    expect(await document.readAsBytes(), deletedDocument);
    expect(await marker.readAsString(), '0');
    expect(await portrait.readAsBytes(), testPng());
  });

  test('concurrent restorations across repositories reactivate exactly once', () async {
    final card = _createdCard();
    await organizationRepository.saveCard(card);
    final snapshot = editCharacterDocument(card);
    await organizationRepository.deleteImported(card.id);
    final other = LocalCharacterRepository(documentsDirectory: () async => organizationDirectory);
    final results = await Future.wait([
      organizationRepository.restoreCard(card.id, snapshot),
      other.restoreCard(card.id, snapshot),
      organizationRepository.restoreCard(card.id, snapshot),
    ]);
    expect(results.where((result) => result.added), hasLength(1));
    expect((await other.loadImported()).single.id, card.id);
  });

  for (final removed in [false, true]) {
    for (final conflict in ['field', 'extension', 'variable']) {
      test('restore rejects $conflict conflict with ${removed ? 'deleted' : 'active'} record', () async {
        final card = _createdCard();
        await organizationRepository.saveCard(card);
        if (removed) await organizationRepository.deleteImported(card.id);
        final directory = Directory.fromUri(
          organizationDirectory.uri.resolve('characters-v1/${card.id}/'),
        );
        final document = File.fromUri(directory.uri.resolve('card.json'));
        final before = await document.readAsBytes();
        final raw = jsonDecode(utf8.decode(editCharacterDocument(card))) as Map<String, dynamic>;
        switch (conflict) {
          case 'field': raw['data']['name'] = '另一个角色';
          case 'extension': raw['data']['extensions']['custom'] = '不能丢失';
          case 'variable': raw['data']['extensions']['tavern_helper'] = {'variables': {'score': 99}};
        }
        await expectLater(
          organizationRepository.restoreCard(card.id, jsonBytes(raw)),
          throwsA(isA<CharacterSaveException>().having((e) => e.issue, 'issue', CharacterSaveIssue.conflict)),
        );
        expect(await document.readAsBytes(), before);
        final marker = File.fromUri(directory.uri.resolve('library-removal.json'));
        expect(await marker.exists(), removed);
        if (removed) expect(await marker.readAsString(), '1');
        expect(await organizationRepository.loadImported(), hasLength(removed ? 0 : 1));
      });
    }
  }

  for (final corruptMarker in [false, true]) {
    test('unreadable ${corruptMarker ? 'removal marker' : 'document'} cannot reactivate', () async {
      final card = _createdCard();
      await organizationRepository.saveCard(card);
      await organizationRepository.deleteImported(card.id);
      final directory = Directory.fromUri(
        organizationDirectory.uri.resolve('characters-v1/${card.id}/'),
      );
      final document = File.fromUri(directory.uri.resolve('card.json'));
      final marker = File.fromUri(directory.uri.resolve('library-removal.json'));
      await (corruptMarker ? marker : document).writeAsString('!');
      final before = await document.readAsBytes();
      await expectLater(
        organizationRepository.restoreCard(card.id, editCharacterDocument(card)),
        throwsA(isA<Exception>()),
      );
      expect(await marker.readAsString(), corruptMarker ? '!' : '1');
      expect(await document.readAsBytes(), before);
    });
  }

  test('missing created record is published from the full snapshot and retries safely', () async {
    final card = _createdCard();
    final snapshot = editCharacterDocument(card);
    expect((await organizationRepository.restoreCard(card.id, snapshot)).added, isTrue);
    expect((await organizationRepository.restoreCard(card.id, snapshot)).added, isFalse);
    expect(sameEditableCharacter((await organizationRepository.loadImported()).single, card), isTrue);
  });

  test('invalid identity or snapshot leaves a deleted card hidden', () async {
    final card = _createdCard();
    await organizationRepository.saveCard(card);
    await organizationRepository.deleteImported(card.id);
    await expectLater(
      organizationRepository.restoreCard('../outside', editCharacterDocument(card)),
      throwsA(isA<CharacterSaveException>()),
    );
    await expectLater(
      organizationRepository.restoreCard(card.id, jsonBytes({'invalid': true})),
      throwsA(isA<Exception>()),
    );
    final raw = jsonDecode(utf8.decode(editCharacterDocument(card))) as Map<String, dynamic>;
    raw['id'] = 'different-id';
    await expectLater(
      organizationRepository.restoreCard(card.id, jsonBytes(raw)),
      throwsA(isA<CharacterSaveException>()),
    );
    expect(await organizationRepository.loadImported(), isEmpty);
  });

  test('old libraries need no migration and organizing preserves original import bytes', () async {
    expect(await organizationRepository.loadOrganization(), isEmpty);
    final draft = decodeCharacterFile(cardPng());
    final saved = await organizationRepository.saveImport(draft);
    final portrait = File(saved.card.portraitPath!);
    final originalPortrait = await portrait.readAsBytes();
    final document = File.fromUri(portrait.uri.resolve('card.json'));
    final originalDocument = await document.readAsBytes();
    await organizationRepository.updateOrganization(
      draft.card.id,
      isFavorite: true,
      tags: ['  自定义  ', 'CUSTOM', 'custom', ''],
    );
    await organizationRepository.updateOrganization(
      'lin-du',
      isFavorite: true,
      tags: ['日常'],
    );
    final reopened = LocalCharacterRepository(
      documentsDirectory: () async => organizationDirectory,
    );
    final organization = await reopened.loadOrganization();
    expect(organization[draft.card.id]!.isFavorite, isTrue);
    expect(organization[draft.card.id]!.tags, ['自定义', 'CUSTOM']);
    expect(organization['lin-du']!.isFavorite, isTrue);
    expect((await reopened.saveImport(draft)).added, isFalse);
    expect((await reopened.loadImported()).single.tags, draft.card.tags);
    expect(await portrait.readAsBytes(), originalPortrait);
    expect(await document.readAsBytes(), originalDocument);
    expect((await reopened.loadOrganization())[draft.card.id]!.tags, [
      '自定义',
      'CUSTOM',
    ]);
  });

  test(
    'concurrent repositories merge partial changes and unrelated identities',
    () async {
      final other = LocalCharacterRepository(
        documentsDirectory: () async => organizationDirectory,
      );
      await Future.wait([
        organizationRepository.updateOrganization('lin-du', isFavorite: true),
        other.updateOrganization('lin-du', tags: ['悬疑']),
        other.updateOrganization('test-character', tags: ['测试']),
      ]);
      final result = await other.loadOrganization();
      expect(result['lin-du']!.isFavorite, isTrue);
      expect(result['lin-du']!.tags, ['悬疑']);
      expect(result['test-character']!.tags, ['测试']);
      await organizationRepository.updateOrganization(
        'lin-du',
        isFavorite: false,
        tags: [],
      );
      final cleared = await organizationRepository.loadOrganization();
      expect(cleared.containsKey('lin-du'), isFalse);
      expect(cleared['test-character']!.tags, ['测试']);
    },
  );

  for (final bad in [
    '{broken',
    '{"version":2,"characters":{}}',
    '{"version":1,"characters":{"lin-du":{"favorite":"yes","tags":[]}}}',
  ]) {
    test('corrupt or newer organization is not overwritten: $bad', () async {
      final file = File.fromUri(
        organizationDirectory.uri.resolve('nyx-character-organization.json'),
      );
      await file.writeAsString(bad);
      await expectLater(
        organizationRepository.loadOrganization(),
        throwsFormatException,
      );
      await expectLater(
        organizationRepository.updateOrganization('lin-du', isFavorite: true),
        throwsFormatException,
      );
      expect(await file.readAsString(), bad);
      final draft = decodeCharacterFile(cardDocument());
      expect((await organizationRepository.saveImport(draft)).added, isTrue);
      expect(await organizationRepository.loadImported(), hasLength(1));
    });
  }

  test(
    'invalid identities and tag limits never replace valid organization',
    () async {
      await organizationRepository.updateOrganization(
        'lin-du',
        isFavorite: true,
      );
      final file = File.fromUri(
        organizationDirectory.uri.resolve('nyx-character-organization.json'),
      );
      final before = await file.readAsBytes();
      await expectLater(
        organizationRepository.updateOrganization(
          '../outside',
          isFavorite: true,
        ),
        throwsFormatException,
      );
      for (final tags in [
        List.generate(21, (index) => 'tag$index'),
        ['x' * 41],
        ['bad\u0000tag'],
      ]) {
        await expectLater(
          organizationRepository.updateOrganization('lin-du', tags: tags),
          throwsFormatException,
        );
      }
      expect(await file.readAsBytes(), before);
      expect(jsonDecode(utf8.decode(before))['version'], 1);
    },
  );

  test(
    'oversized organization cannot be replaced but imports remain readable',
    () async {
      final file = File.fromUri(
        organizationDirectory.uri.resolve('nyx-character-organization.json'),
      );
      final draft = decodeCharacterFile(cardDocument());
      await organizationRepository.saveImport(draft);
      final bytes = List<int>.filled(
        CharacterOrganizationMapper.maxBytes + 1,
        32,
      );
      await file.writeAsBytes(bytes);
      await expectLater(
        organizationRepository.loadOrganization(),
        throwsA(isA<DocumentTooLargeException>()),
      );
      await expectLater(
        organizationRepository.updateOrganization('lin-du', isFavorite: true),
        throwsA(isA<DocumentTooLargeException>()),
      );
      expect(await file.readAsBytes(), bytes);
      expect(
        (await organizationRepository.loadImported()).single.id,
        draft.card.id,
      );
    },
  );

  test(
    'preserves original image and card JSON across repository instances',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nyx-cards-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final repository = LocalCharacterRepository(
        documentsDirectory: () async => directory,
      );
      expect(await repository.loadImported(), isEmpty);

      final png = cardPng();
      final draft = decodeCharacterFile(png);
      final result = await repository.saveImport(draft);
      expect(result.added, isTrue);
      final saved = File(result.card.portraitPath!);
      expect(await saved.readAsBytes(), orderedEquals(png));
      final document = File.fromUri(saved.uri.resolve('card.json'));
      expect(await document.readAsBytes(), orderedEquals(draft.sourceDocument));

      final reopened = LocalCharacterRepository(
        documentsDirectory: () async => directory,
      );
      final reloaded = (await reopened.loadImported()).single;
      expect(reloaded.id, draft.card.id);
      expect(reloaded.name, draft.card.name);
      expect(reloaded.hasLorebook, isTrue);
      expect(reloaded.portraitPath, saved.path);
      expect((await reopened.saveImport(draft)).added, isFalse);
      expect(await reopened.loadImported(), hasLength(1));
    },
  );

  test(
    'saves JSON with an explicitly selected portrait and skips staging dirs',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nyx-cards-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final repository = LocalCharacterRepository(
        documentsDirectory: () async => directory,
      );
      final image = testPng();
      final draft = decodeCharacterFile(cardDocument()).withPortrait(image);
      await repository.saveImport(draft);
      await Directory.fromUri(
        directory.uri.resolve('characters-v1/.import-pending/'),
      ).create();
      final reloaded = (await repository.loadImported()).single;
      expect(
        await File(reloaded.portraitPath!).readAsBytes(),
        orderedEquals(image),
      );
    },
  );
}

CharacterCard _createdCard() => decodeCharacterDocument(jsonBytes({
  'spec': 'chara_card_v3', 'spec_version': '3.0',
  'data': {
    'name': '本地创建', 'description': '完整描述', 'personality': '沉稳',
    'scenario': '雨夜', 'first_mes': '初次见面', 'mes_example': '<START>\n示例',
    'system_prompt': '系统提示', 'post_history_instructions': '末尾提示',
    'alternate_greetings': ['开场二', '开场三'], 'tags': ['本地', '测试'],
    'creator_notes': '作者备注', 'creator': '测试作者', 'character_version': '1.2',
    'extensions': {'depth_prompt': {'prompt': '深度提示', 'depth': 3, 'role': 'system'}},
  },
}), id: '0123456789abcdef0123456789abcdef');
