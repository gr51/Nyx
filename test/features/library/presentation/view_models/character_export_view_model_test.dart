// 验证导出状态隔离重复请求，取消后可重试且页面释放后不再通知。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

import '../../../../support/memory_character_repository.dart';

void main() {
  test('export preserves local organization and combined filters', () async {
    final repository = MemoryCharacterRepository();
    final model = LibraryViewModel(repository: repository);
    addTearDown(model.dispose);
    await model.loadImported();
    final card = builtInCharacters.first;
    expect(await model.toggleFavorite(card), isTrue);
    expect(await model.updateTags(card, ['本地标签']), isTrue);
    model.updateFavoritesOnly(true);
    model.updateTag('本地标签');
    model.updateQuery(card.name);
    model.updateSort(LibrarySort.favoritesFirst);
    final organization = repository.organization[card.id];
    repository.onExport = (_) async => CharacterExportResult.saved;

    expect(await model.exportCard(card), CharacterExportResult.saved);

    expect(repository.organization[card.id], same(organization));
    expect(model.organizationFor(card).isFavorite, isTrue);
    expect(model.organizationFor(card).tags, ['本地标签']);
    expect(model.favoritesOnly, isTrue);
    expect(model.tag, '本地标签');
    expect(model.query, card.name);
    expect(model.sort, LibrarySort.favoritesFirst);
    expect(model.visibleCharacters.map((value) => value.id), [card.id]);
    expect(repository.exportedCard, same(card));
    expect(repository.saveAttempts, 0);
  });

  test('serializes exports and allows another attempt after cancel', () async {
    final completion = Completer<CharacterExportResult>();
    final repository = MemoryCharacterRepository()
      ..onExport = (_) => completion.future;
    final model = LibraryViewModel(repository: repository);
    addTearDown(model.dispose);
    final card = builtInCharacters.first;
    final pending = model.exportCard(card);
    expect(model.exportingId, card.id);
    expect(await model.exportCard(card), isNull);
    expect(repository.exportAttempts, 1);
    completion.complete(CharacterExportResult.cancelled);
    expect(await pending, CharacterExportResult.cancelled);
    expect(model.exportingId, isNull);
    repository.onExport = (_) async => CharacterExportResult.saved;
    expect(await model.exportCard(card), CharacterExportResult.saved);
    expect(repository.exportAttempts, 2);
  });

  test('failure clears busy state and retains typed issue', () async {
    final repository = MemoryCharacterRepository()
      ..onExport = (_) async {
        throw const CharacterExportException(
          CharacterExportIssue.missingSource,
        );
      };
    final model = LibraryViewModel(repository: repository);
    addTearDown(model.dispose);
    await expectLater(
      model.exportCard(builtInCharacters.first),
      throwsA(
        isA<CharacterExportException>().having(
          (error) => error.issue,
          'issue',
          CharacterExportIssue.missingSource,
        ),
      ),
    );
    expect(model.exportingId, isNull);
  });

  test(
    'completion after disposal does not notify or start another export',
    () async {
      final completion = Completer<CharacterExportResult>();
      final repository = MemoryCharacterRepository()
        ..onExport = (_) => completion.future;
      final model = LibraryViewModel(repository: repository);
      var notifications = 0;
      model.addListener(() => notifications++);
      final pending = model.exportCard(builtInCharacters.first);
      expect(notifications, 1);
      model.dispose();
      completion.complete(CharacterExportResult.saved);
      expect(await pending, CharacterExportResult.saved);
      expect(notifications, 1);
      expect(await model.exportCard(builtInCharacters.first), isNull);
      expect(repository.exportAttempts, 1);
    },
  );
}
