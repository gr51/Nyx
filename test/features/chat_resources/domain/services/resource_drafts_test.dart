// 验证资源复制重建全部身份并保留规则语义及未修改编辑字段。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_drafts.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/regex_rule_draft.dart';

void main() {
  test('预设和世界书所有嵌套身份重建且修订归零', () {
    final preset = Preset(id: 'preset', name: '预设', revision: 7, prompts: const [
      PresetPrompt(id: 'history', name: '历史', slot: PresetSlot.history),
      PresetPrompt(id: 'prompt', name: '提示', content: '原文'),
    ]);
    final copied = duplicateResourceDraft(preset) as Preset;
    expect(copied.id, isNot(preset.id));
    expect(copied.revision, 0);
    expect(copied.prompts.map((prompt) => prompt.id).toSet().intersection(preset.prompts.map((prompt) => prompt.id).toSet()), isEmpty);
    expect(copied.prompts.last.content, '原文');
    final book = Worldbook(id: 'book', name: '世界书', revision: 9, entries: [
      WorldbookEntry(id: 'entry', keys: const ['塔'], content: '钟楼', sticky: 2, cooldown: 3, delay: 4),
    ]);
    final copy = duplicateResourceDraft(book) as Worldbook;
    expect(copy.id, isNot(book.id));
    expect(copy.revision, 0);
    expect(copy.entries.single.id, isNot(book.entries.single.id));
    expect(copy.entries.single.sticky, 2);
    expect(copy.entries.single.cooldown, 3);
    expect(copy.entries.single.delay, 4);
    expect(book.revision, 9);
  });

  test('正则副本保留edit literal trim且不自动启用', () {
    final original = RegexRule(id: 'regex', name: '规则', revision: 8,
      pattern: '/tower/g', replacement: r'$1', enabled: true,
      trimStrings: const [' ', '\n', 'x', 'x'], runOnEdit: true, literalReplacement: true,
    );
    final copy = duplicateResourceDraft(original) as RegexRule;
    expect(copy.id, isNot(original.id));
    expect(copy.revision, 0);
    expect(copy.enabled, isFalse);
    expect(copy.runOnEdit, isTrue);
    expect(copy.literalReplacement, isTrue);
    expect(copy.trimStrings, original.trimStrings);
    final draft = RegexRuleDraft(copy);
    addTearDown(draft.dispose);
    draft.name.text = '仅改名称';
    expect(draft.value.trimStrings, original.trimStrings);
    expect(draft.value.runOnEdit, isTrue);
    expect(draft.value.literalReplacement, isTrue);
  });

  test('快捷短语复制不裁剪动作名空白', () {
    const original = QuickPhrase(id: 'phrase', name: '短语', revision: 1, actionName: ' 动作 ', text: '正文');
    final copy = duplicateResourceDraft(original) as QuickPhrase;
    expect(copy.actionName, ' 动作 ');
    expect(copy.revision, 0);
  });
}
