// 验证原始 ST 文档的字节、结构、数量和正文上限及畸形输入分类。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_document.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';

import 'st_preset_fixture.dart';

Matcher _fails(ResourceImportIssue issue) => throwsA(
  isA<ResourceImportException>().having((error) => error.issue, 'issue', issue),
);

Map<String, dynamic> _read(Map<String, dynamic> document) =>
    StPresetDocument.read(utf8.encode(jsonEncode(document)));

void main() {
  test('invalid UTF8, duplicate keys and malformed JSON fail as unreadable', () {
    for (final bytes in [
      const [0xff],
      utf8.encode('{"prompts":['),
      utf8.encode('{"prompts":[],"prompts":[]}'),
      utf8.encode(r'{"prompts":[{"identifier":"a","\u0069dentifier":"b"}]}'),
      utf8.encode('{"prompts":[],"extra":{"a":1,"a":2}}'),
    ]) {
      expect(() => StPresetDocument.read(bytes), _fails(ResourceImportIssue.unreadable));
    }
  });

  test('invalid root or owner/order structures are unrecognized', () {
    final malformed = <Object?>[
      [], null, {'prompts': {}},
      {'prompts': [], 'prompt_order': null},
      {'prompts': [], 'prompt_order': [null]},
      {'prompts': [], 'prompt_order': [{'character_id': true, 'order': []}]},
      {'prompts': [], 'prompt_order': [{'character_id': '', 'order': []}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7.5, 'order': []}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': {}}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': [null]}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': [{'identifier': 1}]}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': [{'identifier': 'a', 'enabled': null}]}]},
      {'prompts': [], 'prompt_order': [
        {'character_id': 7, 'order': []},
        {'character_id': '7', 'order': []},
      ]},
    ];
    for (final value in malformed) {
      expect(() => StPresetDocument.read(utf8.encode(jsonEncode(value))), _fails(ResourceImportIssue.unrecognized));
    }
  });

  test('shared parser retains the preset depth and numeric failure classes', () {
    Object? nested = 0;
    for (var depth = 0; depth < 7; depth++) {
      nested = [nested];
    }
    final boundary = {'prompts': [], 'unknown': nested};
    expect(_read(boundary), boundary);
    expect(
      () => _read({'prompts': [], 'unknown': [nested]}),
      _fails(ResourceImportIssue.unreadable),
    );
    for (final number in ['1e999', '-1e999']) {
      expect(
        () => StPresetDocument.read(utf8.encode(
          '{"prompts":[],"unknown":$number}',
        )),
        _fails(ResourceImportIssue.unrecognized),
      );
    }
  });

  test('preset keeps its node budget instead of the regex container limit', () {
    // Root, prompts and unknown containers consume three nodes.
    final boundary = {
      'prompts': [],
      'unknown': List.filled(StPresetDocument.maxNodes - 3, 0),
    };
    expect(_read(boundary), boundary);
    expect(
      () => _read({
        'prompts': [],
        'unknown': List.filled(StPresetDocument.maxNodes - 2, 0),
      }),
      _fails(ResourceImportIssue.tooLarge),
    );
  });

  test('all external arrays, keys, values, identifiers and owners are bounded', () {
    final oversized = <Map<String, dynamic>>[
      {'prompts': List.filled(ResourceCatalogLimits.prompts + 1, null)},
      {'prompts': [], 'prompt_order': [
        for (var i = 0; i <= StPresetDocument.maxOrders; i++)
          {'character_id': i, 'order': []},
      ]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': [
        for (var i = 0; i <= ResourceCatalogLimits.prompts; i++)
          {'identifier': 'p$i'},
      ]}]},
      {'prompts': [], 'prompt_order': [{
        'character_id': ''.padRight(StPresetSource.maxCharacterId + 1, 'x'),
        'order': [],
      }]},
      {'prompts': [{'identifier': ''.padRight(StPresetDocument.maxIdentifier + 1, 'x')}]},
      {'prompts': [], 'prompt_order': [{'character_id': 7, 'order': [
        {'identifier': ''.padRight(StPresetDocument.maxIdentifier + 1, 'x')},
      ]}]},
      {'prompts': [], ''.padRight(StPresetDocument.maxIdentifier + 1, 'k'): 1},
      {'prompts': [], 'unknown': ''.padRight(StPresetDocument.maxString + 1, 'x')},
      {'prompts': [], 'unknown': List.filled(StPresetDocument.maxNodes, 0)},
      {'prompts': [{'identifier': 'marker', 'marker': true,
        'content': ''.padRight(ResourceCatalogLimits.promptContent + 1, 'x')}]},
      {'prompts': [
        for (var i = 0; i < 9; i++)
          {'identifier': 'p$i', 'injection_position': 9,
            'content': ''.padRight(ResourceCatalogLimits.promptContent, 'x')},
      ]},
    ];
    for (var index = 0; index < oversized.length; index++) {
      expect(() => _read(oversized[index]), _fails(ResourceImportIssue.tooLarge), reason: 'case $index');
    }
  });

  test('byte limit counts UTF8 bytes and not only Dart string length', () {
    final document = <String, dynamic>{
      'prompts': [],
      'unknown': List.filled(4, ''.padRight(200000, '界')),
    };
    final text = jsonEncode(document);
    expect(text.length, lessThan(StPresetSource.maxBytes));
    expect(utf8.encode(text).length, greaterThan(StPresetSource.maxBytes));
    expect(() => StPresetDocument.read(utf8.encode(text)), _fails(ResourceImportIssue.tooLarge));
    expect(() => StPresetDocument.read(List.filled(StPresetSource.maxBytes + 1, 32)), _fails(ResourceImportIssue.tooLarge));
  });

  test('depth cannot cause unbounded recursion; bounded unknown JSON survives', () {
    Object? deep = 0;
    for (var i = 0; i < 10; i++) {
      deep = [deep];
    }
    expect(() => _read({'prompts': [], 'unknown': deep}), _fails(ResourceImportIssue.unreadable));
    final document = syntheticStPresetDocument();
    expect(_read(document), document);
    expect(StPresetDocument.read(StPresetExporter.encode(importSyntheticStPreset(document: document))), document);
  });

  test('boundary values including archived content remain readable', () {
    final document = <String, dynamic>{
      'prompts': [
        for (var i = 0; i < 8; i++)
          {'identifier': 'p$i', 'marker': true,
            'content': ''.padRight(ResourceCatalogLimits.promptContent, 'x')},
      ],
      'unknown': ''.padRight(StPresetDocument.maxString, 'x'),
      'prompt_order': [
        for (var i = 0; i < StPresetDocument.maxOrders; i++)
          {'character_id': i, 'order': []},
      ],
    };
    expect(_read(document), document);
    final maximumDefinitions = <String, dynamic>{
      'prompts': [
        for (var i = 0; i < ResourceCatalogLimits.prompts; i++)
          {'identifier': 'marker$i', 'marker': true},
      ],
    };
    final preset = importSyntheticStPreset(document: maximumDefinitions);
    expect(preset.prompts, hasLength(1));
    expect(StPresetDocument.read(StPresetExporter.encode(preset)), maximumDefinitions);
  });
}
