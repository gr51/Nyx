// 构造完全合成的 ST 预设样本，供保真、投影和迁移测试共用。
import 'dart:convert';

import 'package:nyx/features/chat_resources/data/services/st_preset_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

Map<String, dynamic> syntheticStPresetDocument() => {
  'temperature': 0.8,
  'top_p': 0.9,
  'frequency_penalty': 0,
  'presence_penalty': 0.2,
  'openai_max_tokens': 512,
  'new_chat_prompt': '合成开场',
  'new_example_chat_prompt': '合成示例',
  'squash_system_messages': false,
  'future_setting': {'nested': ['合成', 7, null]},
  'prompts': <Map<String, dynamic>>[
    {
      'identifier': 'main',
      'name': '主提示',
      'role': 'system',
      'content': '合成主提示',
      'system_prompt': true,
      'marker': false,
      'injection_position': 0,
      // Inactive metadata must survive without becoming a depth injection.
      'injection_depth': 13,
      'injection_order': 30,
      'injection_trigger': ['normal'],
      'forbid_overrides': true,
      'future': {'nested': [1, true]},
    },
    {
      'identifier': 'chatHistory',
      'name': '历史',
      'marker': true,
      'system_prompt': true,
    },
    {
      'identifier': 'external id /?',
      'name': '自定义',
      'role': 'user',
      'content': '合成正文',
      'marker': false,
      'system_prompt': false,
      'injection_position': 1,
      'injection_depth': 3,
      'injection_order': 72,
      'injection_trigger': ['normal'],
      'forbid_overrides': true,
    },
    {'identifier': 'unknown-marker', 'marker': true, 'content': '归档文本'},
    {
      'identifier': 'unknown-position',
      'content': '不执行',
      'injection_position': 9,
    },
    {
      'identifier': 'continue-only',
      'content': '不执行',
      'injection_trigger': ['continue'],
    },
    {
      'identifier': 'unknown-text',
      'name': '普通自定义',
      'content': '普通文本',
      'injection_trigger': [],
    },
  ],
  'prompt_order': <Map<String, dynamic>>[
    {
      'character_id': 'role-a',
      'extra_owner': 1,
      'order': <Map<String, dynamic>>[
        {
          'identifier': 'external id /?',
          'enabled': true,
          'extra_entry': {'x': 1},
        },
        {'identifier': 'main', 'enabled': false},
        {'identifier': 'unknown-marker', 'enabled': true},
        {'identifier': 'chatHistory', 'enabled': true},
        {'identifier': 'unknown-position', 'enabled': true},
        {'identifier': 'continue-only', 'enabled': true},
      ],
    },
    {
      'character_id': 'role-b',
      'order': <Map<String, dynamic>>[
        {'identifier': 'main', 'enabled': true},
        {'identifier': 'external id /?', 'enabled': false},
        {'identifier': 'chatHistory', 'enabled': true},
      ],
    },
    {
      'character_id': 100001,
      'order': <Map<String, dynamic>>[
        {'identifier': 'main', 'enabled': true},
        {'identifier': 'chatHistory', 'enabled': true},
        {'identifier': 'external id /?', 'enabled': false},
      ],
    },
  ],
};

Preset importSyntheticStPreset({
  Map<String, dynamic>? document,
  String? characterId,
}) {
  var next = 0;
  return importStPreset(
    utf8.encode(jsonEncode(document ?? syntheticStPresetDocument())),
    name: '合成预设',
    characterId: characterId,
    newId: () => 'local-${++next}',
  );
}
