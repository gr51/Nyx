// 验证世界书导出含时序与正则字面替换不可表示时显式拒绝。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_resource_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';

void main() {
  test('世界书时序与禁用状态导出无损', () {
    final book = Worldbook(
      id: 'book',
      name: '世界书',
      entries: [
        WorldbookEntry(
          id: 'entry',
          keys: const ['塔'],
          content: '钟楼',
          enabled: false,
          sticky: 3,
          cooldown: 4,
          delay: 5,
        ),
      ],
    );
    final root = jsonDecode(utf8.decode(exportStResource(book))) as Map;
    final entry = (root['entries'] as Map)['0'] as Map;
    expect(entry['sticky'], 3);
    expect(entry['cooldown'], 4);
    expect(entry['delay'], 5);
    expect(entry['disable'], true);
    expect(root.containsKey('defaultPresetId'), false);
  });
  test('不静默丢失旧规则字面量语义', () {
    final rule = RegexRule(
      id: 'rule',
      name: '规则',
      pattern: '/tower/g',
      replacement: r'$1',
      literalReplacement: true,
      runOnEdit: true,
    );
    expect(() => exportStResource(rule), throwsArgumentError);
    final regular = jsonDecode(
      utf8.decode(exportStResource(rule.copyWith(literalReplacement: false))),
    ) as Map;
    expect(regular['runOnEdit'], true);
    expect(regular['replaceString'], r'$1');
  });
}
