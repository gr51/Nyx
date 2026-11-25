// 回归最低激活数补扫与时序状态组合，显式深度和递归排除不能被补扫绕过。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

void main() {
  List<String> scan(List<WorldbookEntry> entries, {int minimum = 1, bool recursive = false}) => activateWorldbooks(
    books: [Worldbook(id: 'book', name: '世界书', entries: entries)],
    messages: ['old', 'middle', 'now'],
    settings: WorldbookScanSettings(scanDepth: 1, minimumActivations: minimum, recursive: recursive),
  ).before;

  test('逐条扩大默认扫描范围但显式词条深度保持不变', () {
    final old = WorldbookEntry(id: 'old', keys: const ['old'], content: '旧');
    final near = WorldbookEntry(id: 'near', keys: const ['middle'], content: '近');
    expect(scan([old, near]), ['近']);
    expect(scan([old, near], minimum: 2), ['旧', '近']);
    expect(scan([old.copyWith(scanDepth: () => 1)], minimum: 2), isEmpty);
    expect(scan([old], minimum: 0), isEmpty);
  });

  test('补扫不把递归正文泄漏给excludeRecursion词条', () {
    expect(scan([
      WorldbookEntry(id: 'seed', keys: const ['now'], content: 'secret'),
      WorldbookEntry(id: 'leak', keys: const ['secret'], content: '不应出现', excludeRecursion: true),
      WorldbookEntry(id: 'old', keys: const ['old'], content: '历史', excludeRecursion: true),
    ], minimum: 3, recursive: true), ['secret', '历史']);
  });
}
