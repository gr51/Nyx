// 验证预设导出保持提示词身份顺序、启用状态、位置与采样且无连接字段。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_preset_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

void main() {
  test('内置标识和自定义排序独立于本地身份', () {
    final preset = Preset(
      id: 'local',
      name: '预设',
      prompts: [
        ...standardPresetPrompts(),
        const PresetPrompt(
          id: 'custom',
          name: '自定义',
          content: '正文',
          enabled: false,
          depth: 3,
          cardOverride: false,
        ),
      ],
    );
    final root =
        jsonDecode(utf8.decode(StPresetExporter.encode(preset))) as Map;
    final prompts = root['prompts'] as List;
    final custom = prompts.last as Map;
    expect(custom['identifier'], 'custom');
    expect(custom['injection_depth'], 3);
    expect(custom['forbid_overrides'], true);
    final order =
        ((root['prompt_order'] as List).single as Map)['order'] as List;
    expect((order.last as Map)['enabled'], false);
    expect(root.containsKey('api_key'), false);
    expect(root.containsKey('defaultPresetId'), false);
    expect(preset.revision, 0);
  });
}
