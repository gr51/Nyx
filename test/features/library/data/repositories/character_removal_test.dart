// 验证软移除不删除原卡和整理侧车，并阻止移除后的新会话准入。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/presentation/view_models/character_editor_view_model.dart';
import '../../../../support/character_card_fixture.dart';

void main() {
  test('removed import is preserved and reimport restores its local state', () async {
    final root = await Directory.systemTemp.createTemp('nyx-removal-');
    addTearDown(() => root.delete(recursive: true));
    final repository = LocalCharacterRepository(documentsDirectory: () async => root);
    final draft = decodeCharacterFile(cardPng());
    final card = (await repository.saveImport(draft)).card;
    await repository.updateOrganization(card.id, isFavorite: true, tags: ['本地标签']);
    final original = await File(card.portraitPath!).readAsBytes();
    final stale = CharacterEditorViewModel(repository, card);
    addTearDown(stale.dispose);
    await repository.deleteImported(card.id);
    expect(await repository.loadImported(), isEmpty);
    var called = false;
    expect(await repository.withAvailableImported(card.id, (_) => called = true), isFalse);
    expect(called, isFalse);
    expect(await File(card.portraitPath!).readAsBytes(), original);
    stale.fields[CharacterField.name]!.text = '不应复活';
    expect(await stale.save(), isFalse);
    expect((await repository.saveImport(draft)).added, isTrue);
    expect(await repository.withAvailableImported(card.id, (_) => called = true), isTrue);
    expect(called, isTrue);
    expect((await repository.loadOrganization())[card.id]!.isFavorite, isTrue);
  });
}
