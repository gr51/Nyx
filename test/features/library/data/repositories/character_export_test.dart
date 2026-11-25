// 验证仓库只导出已保存卡片原文，区分保存取消与失败并拒绝危险来源。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  late Directory directory;
  late LocalCharacterRepository repository;
  late LocalDocumentSaveResult saveResult;
  LocalDocumentSaveIssue? saveIssue;
  Uint8List? written;
  var saves = 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-card-export-');
    saveResult = LocalDocumentSaveResult.saved;
    saveIssue = null;
    written = null;
    saves = 0;
    repository = LocalCharacterRepository(
      documentsDirectory: () async => directory,
      saveDocument:
          ({required suggestedName, required mimeType, required bytes}) async {
            saves++;
            expect(mimeType, 'application/json');
            expect(suggestedName, endsWith('.json'));
            if (saveIssue case final issue?) {
              throw LocalDocumentSaveException(issue);
            }
            written = bytes;
            return saveResult;
          },
    );
  });

  tearDown(() async => directory.delete(recursive: true));

  test('exports stored JSON without private portrait path', () async {
    final draft = decodeCharacterFile(cardPng());
    final saved = await repository.saveImport(draft);
    final reloaded = (await repository.loadImported()).single;
    expect(await repository.exportCard(reloaded), CharacterExportResult.saved);
    expect(saves, 1);
    expect(
      jsonDecode(utf8.decode(written!)),
      jsonDecode(utf8.decode(cardDocument())),
    );
    expect(utf8.decode(written!), isNot(contains(saved.card.portraitPath!)));
    final source = File.fromUri(
      directory.uri.resolve('characters-v1/${saved.card.id}/card.json'),
    );
    expect(await source.readAsBytes(), draft.sourceDocument);
  });

  test('cancellation is a separate normal outcome', () async {
    saveResult = LocalDocumentSaveResult.cancelled;
    expect(
      await repository.exportCard(builtInCharacters.first),
      CharacterExportResult.cancelled,
    );
  });

  for (final (platform, domain) in [
    (LocalDocumentSaveIssue.busy, CharacterExportIssue.busy),
    (LocalDocumentSaveIssue.unavailable, CharacterExportIssue.unavailable),
    (LocalDocumentSaveIssue.failed, CharacterExportIssue.saveFailed),
  ]) {
    test('maps platform $platform failure to domain $domain', () async {
      saveIssue = platform;
      await expectLater(
        repository.exportCard(builtInCharacters.first),
        throwsA(
          isA<CharacterExportException>().having(
            (error) => error.issue,
            'issue',
            domain,
          ),
        ),
      );
    });
  }

  test('missing source never opens the save picker', () async {
    final card = decodeCharacterFile(cardDocument()).card;
    await expectLater(
      repository.exportCard(card),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.missingSource,
        ),
      ),
    );
    expect(saves, 0);
  });

  test('invalid stored metadata never exports a lossy fallback', () async {
    final saved = await repository.saveImport(
      decodeCharacterFile(cardDocument()),
    );
    final source = File.fromUri(
      directory.uri.resolve('characters-v1/${saved.card.id}/card.json'),
    );
    await source.writeAsString('{broken');
    await expectLater(
      repository.exportCard(saved.card),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.invalidCard,
        ),
      ),
    );
    expect(saves, 0);
  });

  test('oversized stored source fails before save', () async {
    final saved = await repository.saveImport(
      decodeCharacterFile(cardDocument()),
    );
    final source = File.fromUri(
      directory.uri.resolve('characters-v1/${saved.card.id}/card.json'),
    );
    await source.writeAsBytes(Uint8List(maxCardDocumentBytes + 1));
    await expectLater(
      repository.exportCard(saved.card),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.tooLarge,
        ),
      ),
    );
    expect(saves, 0);
  });

  test('does not derive file access from a card id or portrait path', () async {
    const card = CharacterCard(
      id: '../sessions-v1',
      name: '不可信卡',
      description: '',
      tags: [],
      openingMessage: '',
      source: TestCharacterSource.imported,
      portraitPath: '/data/private/session.json',
    );
    await expectLater(
      repository.exportCard(card),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.invalidCard,
        ),
      ),
    );
    expect(saves, 0);
  });
}
