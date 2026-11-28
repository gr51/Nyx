// 验证资源文件选择：按资源种类转换、文件名作为名称、一个文件带来多条正则、取消选择，以及读取失败的归类。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';

Uint8List _bytes(Object? json) => utf8.encode(jsonEncode(json));

final _preset = _bytes({
  'prompts': [
    {'identifier': 'main', 'name': 'Main', 'content': '写下一段。'},
  ],
});

final _worldbook = _bytes({
  'entries': {
    '0': {
      'key': ['钟楼'],
      'content': '钟楼在北边。',
    },
  },
});

final _regex = _bytes([
  {
    'scriptName': '去掉思考',
    'findRegex': '/<think>.*?</think>/gs',
    'replaceString': '',
    'placement': [2],
  },
  {
    'findRegex': 'cat',
    'replaceString': 'dog',
    'placement': [1],
    'promptOnly': true,
  },
]);

ResourceImportFiles _files(Future<LocalFile?> Function() pick) =>
    ResourceImportFiles(
      pick: ({required extensions, required maxBytes}) => pick(),
    );

Matcher _fails(ResourceImportIssue issue) => throwsA(
  isA<ResourceImportException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  test('asks for one JSON file of bounded size', () async {
    List<String>? asked;
    int? limit;
    final files = ResourceImportFiles(
      pick: ({required extensions, required maxBytes}) async {
        asked = extensions;
        limit = maxBytes;
        return null;
      },
    );

    expect(await files.pick(ResourceKind.preset), isEmpty);
    expect(asked, ['json']);
    expect(limit, ResourceImportFiles.maxFileBytes);
    expect(limit, ResourceCatalogLimits.worldbookSource);
  });

  test('the file name without its extension names the preset', () async {
    for (final (file, name) in [
      ('细致叙事.json', '细致叙事'),
      ('Roleplay v2.JSON', 'Roleplay v2'),
      ('no-extension', 'no-extension'),
      ('.json', '导入的预设'),
    ]) {
      final found = await _files(() async => (name: file, bytes: _preset))
          .pick(ResourceKind.preset);
      final preset = found.single as Preset;

      expect(preset.name, name);
      expect(preset.prompts.map((p) => p.slot), [
        PresetSlot.main,
        PresetSlot.history,
      ]);
    }
  });

  test('a worldbook file becomes a worldbook named after the file', () async {
    for (final (file, name) in [('北城.json', '北城'), ('.json', '导入的世界书')]) {
      final found = await _files(() async => (name: file, bytes: _worldbook))
          .pick(ResourceKind.worldbook);
      final book = found.single as Worldbook;

      expect(book.name, name);
      expect(book.entries.single.keys, ['钟楼']);
    }
  });

  test('a file of regex scripts brings every rule in it', () async {
    final found = await _files(() async => (name: '清理.json', bytes: _regex))
        .pick(ResourceKind.regex);
    final rules = found.cast<RegexRule>();

    // A script without a name of its own takes the file's.
    expect(rules.map((rule) => rule.name), ['去掉思考', '清理']);
    expect(rules.map((rule) => rule.scope), [
      RegexScope.message,
      RegexScope.prompt,
    ]);
    expect(rules.map((rule) => rule.id).toSet(), hasLength(2));
  });

  test('a file of another kind of resource is not recognized', () async {
    await expectLater(
      _files(() async => (name: 'a.json', bytes: _worldbook))
          .pick(ResourceKind.preset),
      _fails(ResourceImportIssue.unrecognized),
    );
    await expectLater(
      _files(() async => (name: 'a.json', bytes: _preset))
          .pick(ResourceKind.worldbook),
      _fails(ResourceImportIssue.unrecognized),
    );
    await expectLater(
      _files(() async => (name: 'a.json', bytes: _preset))
          .pick(ResourceKind.regex),
      _fails(ResourceImportIssue.unrecognized),
    );
  });

  test('quick phrases have no file to import', () async {
    await expectLater(
      _files(() async => (name: 'a.json', bytes: _preset))
          .pick(ResourceKind.quickPhrase),
      _fails(ResourceImportIssue.unrecognized),
    );
  });

  test('a file that cannot be read or used tells why', () async {
    for (final kind in [
      ResourceKind.preset,
      ResourceKind.worldbook,
      ResourceKind.regex,
    ]) {
      await expectLater(
        _files(() async => throw const LocalDocumentTooLarge()).pick(kind),
        _fails(ResourceImportIssue.tooLarge),
      );
      await expectLater(
        _files(() async => throw Exception('picker failed')).pick(kind),
        _fails(ResourceImportIssue.unreadable),
      );
      await expectLater(
        _files(() async => (name: 'a.json', bytes: _bytes(['x']))).pick(kind),
        _fails(ResourceImportIssue.unrecognized),
      );
      await expectLater(
        _files(() async => (name: 'a.json', bytes: Uint8List.fromList([0x7b])))
            .pick(kind),
        _fails(ResourceImportIssue.unreadable),
      );
    }
  });
}
