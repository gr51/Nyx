// 验证共享目录按名称与内容本地搜索，空查询、无匹配和过滤后的数量限制不触发写入。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/workshop_resources_view_model.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  final catalog = ResourceCatalogSnapshot(
    presets: [
      Preset(
        id: 'preset',
        name: 'Preset Name',
        prompts: const [
          PresetPrompt(
            id: 'hidden',
            name: 'Prompt Title',
            content: 'Prompt Body',
            enabled: false,
          ),
          PresetPrompt(id: 'history', name: '历史', slot: PresetSlot.history),
        ],
        newChatPrompt: 'Chat Heading',
        newExampleChatPrompt: 'Example Heading',
      ),
    ],
    worldbooks: [
      Worldbook(
        id: 'book',
        name: 'Book Name',
        entries: [
          WorldbookEntry(
            id: 'entry',
            name: 'Entry Title',
            content: 'Entry Body',
            keys: const ['Primary Key'],
            secondaryKeys: const ['Secondary Key'],
            group: 'Group Name',
            enabled: false,
          ),
        ],
      ),
    ],
    regexRules: [
      RegexRule(
        id: 'regex',
        name: 'Regex Name',
        pattern: '/Pattern/gi',
        replacement: r'$1 Replacement',
        trimStrings: const ['Trim Text'],
        enabled: false,
      ),
    ],
    quickPhrases: const [
      QuickPhrase(
        id: 'phrase',
        name: 'Phrase Name',
        actionName: 'Action Label',
        text: 'Phrase Body',
      ),
    ],
  );
  final queries = {
    ResourceKind.preset: [
      'preset name', 'prompt title', 'prompt body', 'chat heading',
      'example heading',
    ],
    ResourceKind.worldbook: [
      'book name', 'entry title', 'entry body', 'primary key',
      'secondary key', 'group name',
    ],
    ResourceKind.regex: ['regex name', '/pattern/gi', r'$1', 'trim text'],
    ResourceKind.quickPhrase: ['phrase name', 'action label', 'phrase body'],
  };

  for (final kind in ResourceKind.values) {
    test('${kind.name} search covers names and disabled nested content', () async {
      final repository = MemoryResourceCatalogRepository(catalog);
      final model = WorkshopResourcesViewModel(repository: repository, kind: kind);
      addTearDown(model.dispose);
      await model.load();
      var notifications = 0;
      model.addListener(() => notifications++);
      for (final query in queries[kind]!) {
        model.search.text = '  ${query.toUpperCase()}  ';
        expect(model.visibleResources, catalog.resources(kind));
      }
      model.search.text = 'not present';
      expect(model.visibleResources, isEmpty);
      expect(model.canAdd, isTrue);
      model.search.text = '  \n ';
      expect(model.visibleResources, catalog.resources(kind));
      model.search.clear();
      expect(model.visibleResources, catalog.resources(kind));
      expect(notifications, greaterThan(0));
      expect(repository.loads, 1);
      expect(repository.saves, 0);
      expect(repository.catalog, same(catalog));
    });
  }

  test('a filtered list cannot evade the per-kind capacity', () async {
    final repository = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        quickPhrases: [
          for (var index = 0; index < ResourceCatalogLimits.resourcesPerKind; index++)
            QuickPhrase(id: 'phrase$index', name: '短语 $index',
                actionName: '动作', text: '文字'),
        ],
      ),
    );
    final model = WorkshopResourcesViewModel(
      repository: repository,
      kind: ResourceKind.quickPhrase,
    );
    addTearDown(model.dispose);
    await model.load();
    model.search.text = '短语 31';
    expect(model.visibleResources, hasLength(1));
    expect(model.canAdd, isFalse);
    model.search.text = '不存在';
    expect(model.visibleResources, isEmpty);
    expect(model.canAdd, isFalse);
    expect(repository.saves, 0);
  });
}
