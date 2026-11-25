// 验证世界书按身份多选跨筛选保留、复制计时字段和有界身份生成。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/worldbook_editor_view_model.dart';

void main() {
  test('选择不随过滤漂移且删除只影响明确ID', () {
    final model = WorldbookEditorViewModel([
      WorldbookEntry(id: 'one', name: '甲', content: '第一'),
      WorldbookEntry(id: 'two', name: '乙', content: '第二'),
    ]);
    addTearDown(model.dispose);
    model.setSelecting(true); model.toggleSelection('one'); model.search('乙');
    expect(model.hiddenSelectedCount, 1);
    model.setEnabled(model.selectedIds, false);
    expect(model.entryById('one')!.enabled, isFalse);
    expect(model.entryById('two')!.enabled, isTrue);
    model.remove(model.selectedIds);
    expect(model.entries.single.id, 'two');
  });
  test('复制新ID保持计时语义且重复ID生成有界失败', () {
    final original = WorldbookEntry(id: 'one', content: '正文', sticky: 2, cooldown: 3, delay: 4);
    final model = WorldbookEditorViewModel([original], newId: () => 'fresh');
    addTearDown(model.dispose);
    expect(model.duplicate('one'), isNull);
    expect(model.entries.last.id, 'fresh');
    expect(model.entries.last.sticky, 2);
    expect(model.duplicate('one'), isNotNull);
    expect(model.entries, hasLength(2));
  });
}
