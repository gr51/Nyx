// 验证编辑 ST 归档时未编辑片段的数字精度、转义、空白与数组身份仍被保留。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_export_repository.dart';

const _precise = r'"precise" : 1234567890123456789012345678901234567890';
const _escaped = r'"escaped" : "\u5408\u6210\/\"\\"';
const _fraction = r'"fraction" : 0.123456789012345678901234567890';
const _metadata = '{$_precise, $_escaped, $_fraction}';

String _document() => '\uFEFF \n{\n'
    '  "prompts" : [\n'
    '    {"identifier":"text", "content" : "before", "unknown" : $_metadata},\n'
    '    {"identifier":"chatHistory","marker":true}\n'
    '  ],\n'
    '  "prompt_order" : [{"character_id":100001,"order":['
    '{"identifier":"text","enabled":true,"unknown":$_metadata},'
    '{"identifier":"chatHistory","enabled":true}]}],\n'
    '  "unknownRoot" : $_metadata\n'
    '}\n';

Preset _import(String document) => importStPreset(
  utf8.encode(document),
  name: '合成',
);

String _export(Preset preset) {
  final bytes = StPresetExporter.encode(preset);
  // UTF8 decoding intentionally removes BOM; inspect it separately.
  expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
  return '\uFEFF${utf8.decode(bytes)}';
}

Preset _editText(Preset preset, PresetPrompt prompt) => preset.copyWith(
  prompts: [prompt, ...preset.prompts.skip(1)],
);

void main() {
  test('editing a leaf keeps every other original byte including huge numbers', () {
    final text = _document();
    final preset = _import(text);
    final edited = _editText(preset, preset.prompts.first.copyWith(content: 'after'));
    expect(_export(edited), text.replaceFirst('"before"', '"after"'));
    expect(_export(preset), text);
  });

  test('inserting and removing fields reuse unknown value and key lexemes', () {
    final text = _document().replaceFirst('"unknown" :', r'"un\u006bnown" :');
    final preset = _import(text);
    final injected = _editText(preset, preset.prompts.first.copyWith(depth: () => 2));
    final output = _export(injected);
    expect(output, contains(r'"un\u006bnown" : '));
    expect(output.split(_metadata), hasLength(4));
    final relative = _editText(injected, injected.prompts.first.copyWith(depth: () => null));
    // Returning to the original compiled value is a no-op against its archive.
    expect(_export(relative), text);
    final withTemperature = _document().replaceFirst('"unknownRoot"', '"temperature":0.8,"unknownRoot"');
    final sampled = _import(withTemperature);
    final cleared = sampled.copyWith(sampling: const SamplingParameters());
    expect(_export(cleared), isNot(contains('"temperature"')));
    expect(_export(cleared).split(_metadata), hasLength(4));
  });

  test('reordered, removed and added array items retain opaque fragments', () {
    final preset = _import(_document());
    final reordered = preset.copyWith(prompts: preset.prompts.reversed.toList());
    final reorderedText = _export(reordered);
    expect(reorderedText.split(_metadata), hasLength(4));
    final order = ((jsonDecode(reorderedText.substring(1)) as Map)['prompt_order'] as List).single as Map;
    expect((order['order'] as List).map((entry) => (entry as Map)['identifier']), ['chatHistory', 'text']);
    final added = preset.copyWith(prompts: [
      ...preset.prompts,
      const PresetPrompt(id: 'new', name: '新增', content: '合成'),
    ]);
    expect(_export(added).split(_metadata), hasLength(4));
    final removed = preset.copyWith(prompts: [preset.prompts.last]);
    expect(_export(removed).split(_metadata), hasLength(2));
  });

  test('cloning a shared order preserves opaque tokens in the private copy', () {
    final preset = importStPreset(
      utf8.encode(_document()),
      name: '合成',
      characterId: 'private-owner',
    );
    final edited = _editText(
      preset,
      preset.prompts.first.copyWith(enabled: false),
    );
    final output = _export(edited);
    // Root, definition, shared entry and the cloned entry all keep the tokens.
    expect(output.split(_metadata), hasLength(5));
    final owners = (jsonDecode(output.substring(1)) as Map)['prompt_order'] as List;
    expect(owners, hasLength(2));
    expect(((owners.first as Map)['order'] as List).first['enabled'], isTrue);
    expect((owners.last as Map)['character_id'], 'private-owner');
    expect(((owners.last as Map)['order'] as List).first['enabled'], isFalse);
  });

  test('export checks byte and archive definition limits after an edit', () {
    final bytes = jsonEncode({'prompts': [], 'unknown': ''});
    final padding = ''.padRight(StPresetSource.maxBytes - utf8.encode(bytes).length, ' ');
    final preset = _import('$padding$bytes');
    expect(() => StPresetExporter.encode(preset.copyWith(newChatPrompt: '合成')), throwsA(
      isA<ResourceExportException>().having((error) => error.issue, 'issue', ResourceExportIssue.tooLarge),
    ));
    final definitions = _import(jsonEncode({'prompts': [
      for (var index = 0; index < 256; index++)
        {'identifier': 'marker$index', 'marker': true},
    ]}));
    expect(() => StPresetExporter.encode(definitions.copyWith(prompts: [
      ...definitions.prompts,
      const PresetPrompt(id: 'new', name: '新增', content: '合成'),
    ])), throwsA(
      isA<ResourceExportException>().having((error) => error.issue, 'issue', ResourceExportIssue.tooLarge),
    ));
  });
}
