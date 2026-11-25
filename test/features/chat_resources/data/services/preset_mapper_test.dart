// 验证预设与目录 JSON 的往返、对多余或错型字段的拒绝，以及旧版预设的升级。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

final _preset = Preset(
  id: 'preset',
  name: '细致叙事',
  revision: 12,
  prompts: const [
    PresetPrompt(
      id: 'main',
      name: '主提示',
      slot: PresetSlot.main,
      content: '以 {{char}} 的口吻回答。',
      cardOverride: false,
    ),
    PresetPrompt(
      id: 'note',
      name: '提醒',
      role: PromptRole.user,
      content: '保持\n简短。',
      depth: 2,
      order: 40,
    ),
    PresetPrompt(
      id: 'persona',
      name: '用户人设',
      slot: PresetSlot.persona,
      role: PromptRole.assistant,
      enabled: false,
    ),
    PresetPrompt(id: 'history', name: '对话记录', slot: PresetSlot.history),
  ],
  sampling: const SamplingParameters(
    temperature: 0.85,
    topP: 1,
    presencePenalty: -0.5,
    maxTokens: 800,
  ),
  newChatPrompt: '[开始]',
  squashSystemMessages: true,
);

Map<String, dynamic> _stored(Preset preset) =>
    jsonDecode(jsonEncode(PresetMapper.encode(preset))) as Map<String, dynamic>;

void main() {
  test('a preset survives being stored and read back', () {
    final restored = PresetMapper.decode(_stored(_preset));

    expect(restored, _preset);
    // A whole number is still a number of the right kind after JSON.
    expect(restored.sampling.topP, 1.0);
    expect(restored.sampling.frequencyPenalty, isNull);
    expect(restored.prompts[1].depth, 2);
    expect(restored.prompts.first.depth, isNull);
    expect(
      PresetMapper.decode(_stored(newPresetDraft(id: 'p', name: '新'))),
      newPresetDraft(id: 'p', name: '新'),
    );
  });

  test('unknown, missing or mistyped fields are malformed', () {
    final changes = <String, void Function(Map<String, dynamic> map)>{
      'extra key': (map) => map['systemPrompt'] = '',
      'missing key': (map) => map.remove('newChatPrompt'),
      'name of the wrong type': (map) => map['name'] = 1,
      'squash of the wrong type': (map) => map['squashSystemMessages'] = 'yes',
      'prompts of the wrong type': (map) => map['prompts'] = {},
      'extra prompt key': (map) => (map['prompts'] as List).first['marker'] = 1,
      'unknown slot': (map) => (map['prompts'] as List).first['slot'] = 'nsfw',
      'unknown role': (map) => (map['prompts'] as List).first['role'] = 'tool',
      'fractional depth': (map) => (map['prompts'] as List)[1]['depth'] = 1.5,
      'fractional order': (map) => (map['prompts'] as List)[1]['order'] = 1.5,
      'extra sampling key': (map) => (map['sampling'] as Map)['topK'] = 40,
      'text for a number': (map) =>
          (map['sampling'] as Map)['temperature'] = '0.8',
      'fractional tokens': (map) => (map['sampling'] as Map)['maxTokens'] = 0.5,
    };

    for (final MapEntry(key: reason, value: change) in changes.entries) {
      final map = _stored(_preset);
      change(map);
      expect(
        () => PresetMapper.decode(map),
        throwsFormatException,
        reason: reason,
      );
    }
    expect(() => PresetMapper.decode('preset'), throwsFormatException);
  });

  test('more prompts than a preset may hold are refused as too large', () {
    final map = _stored(_preset);
    map['prompts'] = List.filled(257, (map['prompts'] as List).first);

    expect(
      () => PresetMapper.decode(map),
      throwsA(
        isA<ResourceCatalogException>().having(
          (error) => error.issue,
          'issue',
          ResourceCatalogIssue.tooLarge,
        ),
      ),
    );
  });

  test('a preset from before prompts keeps its instruction as a prompt', () {
    final preset = PresetMapper.decodeLegacy({
      'id': 'old',
      'name': '旧预设',
      'revision': 3,
      'systemPrompt': '只用短句。',
    });
    final standard = standardPresetPrompts();

    expect([preset.id, preset.name, preset.revision], ['old', '旧预设', 3]);
    expect(preset.prompts.length, standard.length + 1);
    expect(preset.prompts.first, standard.first);
    expect(
      preset.prompts[1],
      const PresetPrompt(
        id: 'legacy-system-prompt',
        name: '系统指令',
        content: '只用短句。',
      ),
    );
    expect(preset.prompts.skip(2), standard.skip(1));
    expect(checkPreset(preset), isNull);
    expect(PresetMapper.decode(_stored(preset)), preset);
    // The new form is not accepted where the old one is expected.
    expect(
      () => PresetMapper.decodeLegacy(_stored(_preset)),
      throwsFormatException,
    );
  });
}
