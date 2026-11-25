// 验证工坊搜索只改变列表投影，不写目录或更改默认配置。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/workshop_resources_view_model.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  test('按种类搜索嵌套世界书内容且搜索不写入', () async {
    final repository = MemoryResourceCatalogRepository(ResourceCatalogSnapshot(
      revision: 1, worldbooks: [
        Worldbook(id: 'book', name: 'Book', revision: 1, entries: [WorldbookEntry(id: 'entry', keys: const ['塔'], content: '正文', group: '天气')]),
      ],
    ));
    final model = WorkshopResourcesViewModel(repository: repository, kind: ResourceKind.worldbook);
    addTearDown(model.dispose);
    expect(await model.load(), isTrue);
    for (final query in ['book', '塔', '正文', '天气']) {
      model.search.text = query;
      expect(model.visibleResources.single.id, 'book');
    }
    model.search.text = '不存在';
    expect(model.visibleResources, isEmpty);
    expect(model.resources, hasLength(1));
    expect(repository.saves, 0);
  });
}
