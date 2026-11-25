// 验证预设文件选择：文件名作为预设名、取消选择，以及读取失败的归类。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/data/services/preset_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_import.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';

Uint8List _bytes(Object? json) => utf8.encode(jsonEncode(json));

final _preset = _bytes({
  'prompts': [
    {'identifier': 'main', 'name': 'Main', 'content': '写下一段。'},
  ],
});

PresetImportFiles _files(Future<LocalFile?> Function() pick) =>
    PresetImportFiles(
      pick: ({required extensions, required maxBytes}) => pick(),
    );

Matcher _fails(PresetImportIssue issue) => throwsA(
  isA<PresetImportException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  test('asks for one JSON file of bounded size', () async {
    List<String>? asked;
    int? limit;
    final files = PresetImportFiles(
      pick: ({required extensions, required maxBytes}) async {
        asked = extensions;
        limit = maxBytes;
        return null;
      },
    );

    expect(await files.pick(), isNull);
    expect(asked, ['json']);
    expect(limit, PresetImportFiles.maxFileBytes);
    expect(limit, 2 * 1024 * 1024);
  });

  test('the file name without its extension names the preset', () async {
    for (final (file, name) in [
      ('细致叙事.json', '细致叙事'),
      ('Roleplay v2.JSON', 'Roleplay v2'),
      ('no-extension', 'no-extension'),
      ('.json', '导入的预设'),
    ]) {
      final preset = await _files(() async => (name: file, bytes: _preset))
          .pick();

      expect(preset!.name, name);
      expect(preset.prompts.map((p) => p.slot), [
        PresetSlot.main,
        PresetSlot.history,
      ]);
    }
  });

  test('a file that cannot be read or used tells why', () async {
    await expectLater(
      _files(() async => throw const LocalDocumentTooLarge()).pick(),
      _fails(PresetImportIssue.tooLarge),
    );
    await expectLater(
      _files(() async => throw Exception('picker failed')).pick(),
      _fails(PresetImportIssue.unreadable),
    );
    await expectLater(
      _files(() async => (name: 'a.json', bytes: _bytes(['x']))).pick(),
      _fails(PresetImportIssue.notPreset),
    );
    await expectLater(
      _files(() async => (name: 'a.json', bytes: Uint8List.fromList([0x7b])))
          .pick(),
      _fails(PresetImportIssue.unreadable),
    );
  });
}
