// 验证本地角色仓库的文件保存、重载、头像保留与重复导入处理。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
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
