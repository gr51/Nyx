// 验证导入确认只调用一次原子追加，取消与筛选不写入。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/resource_import_view_model.dart';

import '../../../../support/memory_resource_catalog_repository.dart';

class _Repository extends MemoryResourceCatalogRepository {
  int appends = 0;
  int? expected;
  @override
  Future<ResourceCatalogSnapshot> append(
    List<CatalogResource> drafts, {
    required int expectedRevision,
  }) async {
    appends++;
    expected = expectedRevision;
    return catalog;
  }
}

void main() {
  test('确认一次追加选中草稿且保持预览修订', () async {
    final repository = _Repository();
    const phrase = QuickPhrase(
      id: 'new',
      name: '短语',
      actionName: '动作',
      text: '正文',
    );
    final model = ResourceImportViewModel(
      repository: repository,
      kind: ResourceKind.quickPhrase,
      expectedRevision: 7,
      existingCount: 0,
      drafts: [phrase],
    );
    addTearDown(model.dispose);
    model.select(phrase, false);
    expect(await model.confirm(), false);
    expect(repository.appends, 0);
    model.select(phrase, true);
    expect(await model.confirm(), true);
    expect(repository.appends, 1);
    expect(repository.expected, 7);
    expect(repository.saves, 0);
  });
}
