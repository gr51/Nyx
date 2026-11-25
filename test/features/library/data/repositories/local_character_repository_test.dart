// 验证本地角色仓库的文件保存、重载、头像保留与重复导入处理。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_organization_mapper.dart';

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
