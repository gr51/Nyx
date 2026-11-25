// 使用合成 ZIP 覆盖 CHARX 边界，确保不读取或执行无关资源。
import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/charx_character_decoder.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

Uint8List _zip(List<ArchiveFile> files) {
  final archive = Archive();
  for (final file in files) { archive.addFile(file); }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}
ArchiveFile _file(String name, List<int> bytes) => ArchiveFile(name, bytes.length, bytes);

void main() {
  final document = utf8.encode(jsonEncode({'spec': 'chara_card_v3', 'data': {
    'name': '归档角色', 'alternate_greetings': [''],
    'extensions': {'unknown': {'keep': true}},
  }}));
  test('only root card is decoded and original JSON is retained', () {
    final bytes = _zip([_file('card.json', document), _file('plugin.js', utf8.encode('throw new Error();'))]);
    final draft = decodeCharacterArchive(bytes);
    expect(draft.card.name, '归档角色');
    expect(draft.card.alternateGreetings, ['']);
    expect(draft.sourceDocument, document);
    expect(draft.portraitBytes, isNull);
  });
  for (final bad in ['../escape', '/absolute', 'a\\b', 'a/./b', 'a:stream', 'a.']) {
    test('rejects unsafe ignored entry $bad', () {
      expect(() => decodeCharacterArchive(_zip([_file('card.json', document), _file(bad, [0])])),
        throwsA(isA<CharacterImportException>()));
    });
  }
  test('rejects case aliases and absent root card', () {
    expect(() => decodeCharacterArchive(_zip([_file('card.json', document), _file('CARD.JSON', document)])),
      throwsA(isA<CharacterImportException>()));
    expect(() => decodeCharacterArchive(_zip([_file('folder/card.json', document)])),
      throwsA(isA<CharacterImportException>()));
  });
  test('rejects large declared output before inflation', () {
    final bytes = _zip([_file('card.json', document)]);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i + 46 <= bytes.length; i++) {
      if (data.getUint32(i, Endian.little) == 0x02014b50) {
        data.setUint32(i + 24, 16 * 1024 * 1024 + 1, Endian.little);
        break;
      }
    }
    expect(() => decodeCharacterArchive(bytes), throwsA(isA<CharacterImportException>()));
  });
  test('rejects symlink attributes even for an ignored file', () {
    final bytes = _zip([_file('card.json', document)]);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i + 46 <= bytes.length; i++) {
      if (data.getUint32(i, Endian.little) == 0x02014b50) {
        data.setUint32(i + 38, 0xa1ff0000, Endian.little);
        break;
      }
    }
    expect(() => decodeCharacterArchive(bytes), throwsA(isA<CharacterImportException>()));
  });
}
