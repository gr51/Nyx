// 验证角色整理状态、组合筛选、失败恢复与异步生命周期，不依赖聊天模型。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_organization.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';

import '../../../../support/character_card_fixture.dart';
import '../../../../support/memory_character_repository.dart';

void main() {
  late MemoryCharacterRepository repository;
  late LibraryViewModel model;
  late CharacterCard imported;

  setUp(() async {
    repository = MemoryCharacterRepository();
    imported = (await repository.saveImport(
      decodeCharacterFile(cardDocument(name: 'Alpha')),
    )).card;
    model = LibraryViewModel(repository: repository);
    await model.loadImported();
  });

  tearDown(() => model.dispose());

  test('favorites and local tags persist across view models without changing card tags', () async {
    expect(await model.toggleFavorite(imported), isTrue);
    expect(
      await model.updateTags(imported, [' Custom ', 'custom', '分类']),
      isTrue,
    );
    final reopened = LibraryViewModel(repository: repository);
    addTearDown(reopened.dispose);
    await reopened.loadImported();
    expect(reopened.organizationFor(imported).isFavorite, isTrue);
    expect(reopened.organizationFor(imported).tags, ['Custom', '分类']);
    expect(imported.tags, ['森林', '冒险']);
    expect(reopened.tagsFor(imported), ['森林', '冒险', 'Custom', '分类']);
    expect(
      () => reopened.organizationFor(imported).tags.add('change'),
      throwsUnsupportedError,
    );
  });

  test('query, favorite, source, format and exact tag conditions intersect and reset', () async {
    await model.toggleFavorite(imported);
    await model.updateTags(imported, ['CUSTOM']);
    model.updateFavoritesOnly(true);
    model.updateSource(TestCharacterSource.imported);
    model.updateFilter(LibraryFilter.v3);
    model.updateTag('custom');
    model.updateQuery(' alpha ');
    model.updateSort(LibrarySort.name);
    expect(model.visibleCharacters.single.id, imported.id);
    model.updateTag('cust');
    expect(model.visibleCharacters, isEmpty);
    model.updateTag('CUSTOM');
    model.updateQuery('CUSTOM');
    expect(model.visibleCharacters.single.id, imported.id);
    model.updateFilter(LibraryFilter.v2);
    expect(model.visibleCharacters, isEmpty);
    model.resetFilters();
    expect(model.hasConstraints, isFalse);
    expect(model.sort, LibrarySort.libraryOrder);
    expect(model.query, isEmpty);
    expect(model.visibleCharacters, hasLength(2));
  });

  test('built-ins can be organized and sorting is deterministic', () async {
    final builtIn = model.visibleCharacters.last;
    expect(await model.toggleFavorite(builtIn), isTrue);
    model.updateSort(LibrarySort.favoritesFirst);
    expect(model.visibleCharacters.first.id, builtIn.id);
    model.updateSort(LibrarySort.name);
    expect(model.visibleCharacters.first.id, imported.id);
    model.updateSort(LibrarySort.libraryOrder);
    expect(model.visibleCharacters.first.id, imported.id);
    model.updateSort(LibrarySort.favoritesFirst);
    model.resetFilters();
    expect(model.sort, LibrarySort.libraryOrder);
    expect(model.visibleCharacters.first.id, imported.id);
    model.updateFavoritesOnly(true);
    expect(model.visibleCharacters.single.id, builtIn.id);
  });

  test(
    'card tags and creator are searchable without local organization',
    () async {
      final draft = decodeCharacterFile(
        jsonBytes({
          'spec': 'chara_card_v2',
          'spec_version': '2.0',
          'data': {...cardFields(name: 'Beta'), 'creator': 'Card Author'},
        }),
      );
      final card = (await repository.saveImport(draft)).card;
      await model.loadImported();
      model.updateQuery('card author');
      expect(model.visibleCharacters.single.id, card.id);
      model.updateFilter(LibraryFilter.v2);
      expect(model.visibleCharacters.single.id, card.id);
      model.updateFilter(LibraryFilter.lorebook);
      expect(model.visibleCharacters.single.id, card.id);
      model.updateQuery('森林');
      expect(model.visibleCharacters, hasLength(2));
      model.updateSource(TestCharacterSource.builtIn);
      expect(model.visibleCharacters, isEmpty);
      model.resetFilters();
      model.updateSource(TestCharacterSource.builtIn);
      expect(model.visibleCharacters.single.id, 'lin-du');
    },
  );

  test(
    'tags deduplicate across cards and clearing local tags keeps source tags',
    () async {
      await model.updateTags(imported, ['FOREST', '森林']);
      await model.updateTags(model.visibleCharacters.last, ['forest']);
      expect(
        model.availableTags.where((tag) => tag.toLowerCase() == 'forest'),
        ['FOREST'],
      );
      expect(model.tagsFor(imported).where((tag) => tag == '森林'), ['森林']);
      await model.updateTags(imported, []);
      expect(model.organizationFor(imported).tags, isEmpty);
      expect(model.tagsFor(imported), imported.tags);
      model.updateTag('FOREST');
      expect(model.visibleCharacters.single.id, 'lin-du');
    },
  );

  test('failed writes leave state unchanged and can be retried', () async {
    repository.failOrganizationSave = true;
    expect(await model.toggleFavorite(imported), isFalse);
    expect(model.organizationFor(imported).isFavorite, isFalse);
    expect(await model.updateTags(imported, ['retry']), isFalse);
    expect(model.organizationFor(imported).tags, isEmpty);
    repository.failOrganizationSave = false;
    expect(await model.updateTags(imported, ['retry']), isTrue);
    expect(await model.toggleFavorite(imported), isTrue);
    expect(model.organizationFor(imported).tags, ['retry']);
  });

  test('failed organization load still shows cards but blocks destructive replacement', () async {
    repository.organization[imported.id] = CharacterOrganization(
      isFavorite: true,
    );
    repository.failOrganizationLoad = true;
    await model.loadImported();
    expect(model.organizationLoadFailed, isTrue);
    expect(model.visibleCharacters, hasLength(2));
    expect(model.canOrganize(imported), isFalse);
    expect(await model.toggleFavorite(imported), isFalse);
    repository.failOrganizationLoad = false;
    await model.loadImported();
    expect(model.organizationLoadFailed, isFalse);
    expect(model.organizationFor(imported).isFavorite, isTrue);
    expect(model.canOrganize(imported), isTrue);
  });

  test(
    'double taps do not race and reload does not undo a pending write',
    () async {
      final gate = Completer<void>();
      repository.organizationSaveGate = gate.future;
      final save = model.toggleFavorite(imported);
      expect(model.canOrganize(imported), isFalse);
      expect(await model.toggleFavorite(imported), isFalse);
      await model.loadImported();
      gate.complete();
      expect(await save, isTrue);
      expect(model.organizationFor(imported).isFavorite, isTrue);
    },
  );

  test(
    'dispose during load and write never notifies a disposed model',
    () async {
      final separate = LibraryViewModel(repository: repository);
      final loading = separate.loadImported();
      separate.dispose();
      await loading;
      final gate = Completer<void>();
      repository.organizationSaveGate = gate.future;
      final writing = model.toggleFavorite(imported);
      model.dispose();
      model = LibraryViewModel();
      gate.complete();
      expect(await writing, isFalse);
    },
  );
}
