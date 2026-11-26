// 验证世界书摘要忠实展示外部位置、运行限制、概率开关及启用词条计数。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/worldbook_labels.dart';

void main() {
  const externalPositions = [
    (WorldbookExternalPosition.beforeAuthorNote, '作者注释之前'),
    (WorldbookExternalPosition.afterAuthorNote, '作者注释之后'),
    (WorldbookExternalPosition.outlet, 'Outlet 插槽'),
    (WorldbookExternalPosition.unknown, '未识别的位置'),
  ];

  for (final (position, label) in externalPositions) {
    test('entry summary shows $label instead of the native fallback', () {
      final entry = WorldbookEntry(
        id: 'external',
        constant: true,
        content: '合成词条正文。',
        compatibility: WorldbookEntryCompatibility(position: position),
      );

      final summary = worldbookEntrySummary(entry);
      final supported = position == WorldbookExternalPosition.beforeAuthorNote ||
          position == WorldbookExternalPosition.afterAuthorNote;
      expect(
        summary,
        supported ? '常驻 · $label · 次序 100' : '常驻 · $label · 次序 100 · 暂不参与生成',
      );
      expect(summary, isNot(contains('角色设定之前')));
      expect(summary, isNot(contains('深度')));
    });
  }

  test('external position also hides a native depth projection', () {
    final entry = WorldbookEntry(
      id: 'external-depth',
      constant: true,
      position: WorldbookPosition.atDepth,
      depth: 7,
      compatibility: const WorldbookEntryCompatibility.unsupported(
        position: WorldbookExternalPosition.outlet,
      ),
    );

    expect(
      worldbookEntrySummary(entry),
      '常驻 · Outlet 插槽 · 次序 100 · 暂不参与生成',
    );
  });

  test('supported positions keep their own labels and depth', () {
    const positions = [
      (WorldbookPosition.beforeCharacter, '角色设定之前'),
      (WorldbookPosition.afterCharacter, '角色设定之后'),
      (WorldbookPosition.examplesTop, '示例对话之前'),
      (WorldbookPosition.examplesBottom, '示例对话之后'),
      (WorldbookPosition.atDepth, '插入对话，深度 7'),
    ];
    for (final (position, label) in positions) {
      final entry = WorldbookEntry(
        id: 'native',
        constant: true,
        position: position,
        depth: 7,
      );

      expect(worldbookEntrySummary(entry), '常驻 · $label · 次序 100');
    }
  });

  test('disabled probability does not advertise a stored 35 percent', () {
    final entry = WorldbookEntry(
      id: 'probability',
      constant: true,
      probability: 35,
      compatibility: WorldbookEntryCompatibility(useProbability: false),
    );

    expect(worldbookEntrySummary(entry), '常驻 · 角色设定之前 · 次序 100');
    expect(entry.probability, 35);
    expect(
      worldbookEntrySummary(entry.copyWith(
        compatibility: entry.compatibility.copyWith(useProbability: true),
      )),
      '常驻 · 角色设定之前 · 次序 100 · 概率 35%',
    );
    expect(
      worldbookEntrySummary(entry.copyWith(
        probability: 100,
        compatibility: entry.compatibility.copyWith(useProbability: true),
      )),
      '常驻 · 角色设定之前 · 次序 100',
    );
  });

  test('a supported position still warns about vector matching', () {
    final entry = WorldbookEntry(
      id: 'vector',
      constant: true,
      compatibility: const WorldbookEntryCompatibility.unsupported(
        vectorized: true,
      ),
    );

    expect(
      worldbookEntrySummary(entry),
      '常驻 · 角色设定之前 · 次序 100 · 暂不参与生成',
    );
  });

  test('book summary counts enabled entries and warns once per entry', () {
    final book = Worldbook(
      id: 'mixed',
      name: '合成世界书',
      entries: [
        WorldbookEntry(id: 'supported'),
        WorldbookEntry(
          id: 'unsupported',
          compatibility: const WorldbookEntryCompatibility.unsupported(
            position: WorldbookExternalPosition.outlet,
            vectorized: true,
          ),
        ),
        WorldbookEntry(
          id: 'disabled-unsupported',
          enabled: false,
          compatibility: const WorldbookEntryCompatibility.unsupported(
            position: WorldbookExternalPosition.unknown,
          ),
        ),
        WorldbookEntry(id: 'disabled-supported', enabled: false),
      ],
    );

    expect(worldbookSummary(book), '启用 2 / 4 个词条，其中 1 个暂不参与生成');
    expect(
      worldbookSummary(book.copyWith(entries: [
        book.entries[0],
        book.entries[1].copyWith(enabled: false),
        book.entries[2],
        book.entries[3],
      ])),
      '启用 1 / 4 个词条',
    );
    expect(
      worldbookSummary(book.copyWith(entries: [
        for (final entry in book.entries) entry.copyWith(enabled: false),
      ])),
      '启用 0 / 4 个词条',
    );
    expect(worldbookSummary(book.copyWith(entries: [])), '启用 0 / 0 个词条');
  });
}
