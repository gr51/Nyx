// 覆盖空开场白、编辑冲突、未知字段和新建角色卡导出。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/library/data/repositories/local_character_repository.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/view_models/character_editor_view_model.dart';

void main() {
  test('edits keep an explicit empty greeting and retain original metadata', () async {
    final root = await Directory.systemTemp.createTemp('nyx-editor-');
    addTearDown(() => root.delete(recursive: true));
    final repository = LocalCharacterRepository(documentsDirectory: () async => root);
    final source = decodeCharacterFile(Uint8List.fromList(utf8.encode(jsonEncode({
      'spec': 'chara_card_v3', 'spec_version': '3.0', 'data': {
        'name': '旧名称', 'alternate_greetings': ['', '第二项'],
        'character_book': {'entries': [{'content': '原世界书'}]},
        'extensions': {'vendor': {'keep': true}},
      },
    }))));
    final saved = (await repository.saveImport(source)).card;
    final draft = CharacterEditorViewModel(repository, saved);
    final stale = CharacterEditorViewModel(repository, saved);
    addTearDown(draft.dispose);
    addTearDown(stale.dispose);
    draft.fields[CharacterField.name]!.text = '新名称';
    expect(await draft.save(), isTrue);
    stale.fields[CharacterField.name]!.text = '过期名称';
    expect(await stale.save(), isFalse);
    expect((await repository.loadImported()).single.alternateGreetings, ['', '第二项']);
    final file = File.fromUri(root.uri.resolve('characters-v1/${saved.id}/card.json'));
    final raw = jsonDecode(await file.readAsString())['data'];
    expect(raw['name'], '新名称');
    expect(raw['character_book']['entries'], [{'content': '原世界书'}]);
    expect(raw['extensions'], {'vendor': {'keep': true}});
  });

  test('manual IDs are exportable while pure whitespace greetings are invalid', () async {
    final root = await Directory.systemTemp.createTemp('nyx-editor-');
    addTearDown(() => root.delete(recursive: true));
    final repository = LocalCharacterRepository(
      documentsDirectory: () async => root,
      saveDocument: ({required suggestedName, required mimeType, required bytes}) async =>
          LocalDocumentSaveResult.saved,
    );
    final draft = CharacterEditorViewModel(repository, null);
    addTearDown(draft.dispose);
    draft.fields[CharacterField.name]!.text = '新建角色';
    draft.addGreeting();
    draft.greetings.single.text = ' \n ';
    await expectLater(repository.saveCard(draft.value), throwsA(isA<CharacterSaveException>()));
    draft.greetings.single.clear();
    expect(await draft.save(), isTrue);
    final card = (await repository.loadImported()).single;
    expect(card.alternateGreetings, ['']);
    expect(await repository.exportCard(card), CharacterExportResult.saved);
  });
}
