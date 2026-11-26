// 验证复制资源重建所有身份并保留提示词、世界书、正则与快捷短语语义。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/st_preset_source.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_drafts.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/regex_rule_draft.dart';

void main() {
  test('preset duplication remaps live and deleted archive bindings together', () {
    final source = Preset(
      id: 'preset', name: '合成',
      prompts: const [
        PresetPrompt(id: 'history', name: '历史', slot: PresetSlot.history),
        PresetPrompt(id: 'added', name: '新增', content: '合成'),
      ],
      stSource: StPresetSource(
        document: '合成不透明归档',
        promptIds: const ['deleted', 'history'],
        characterId: 'owner',
      ),
    );
    final copy = duplicateResourceDraft(source) as Preset;
    expect(copy.stSource!.document, source.stSource!.document);
    expect(copy.stSource!.characterId, 'owner');
    expect(copy.stSource!.promptIds[1], copy.prompts.first.id);
    expect(copy.stSource!.promptIds.first, isNot('deleted'));
    expect(copy.stSource!.promptIds.first, isNot(copy.prompts.last.id));
    expect(copy.stSource!.promptIds.toSet().intersection(source.stSource!.promptIds.toSet()), isEmpty);
    expect(source.stSource!.promptIds, ['deleted', 'history']);
    expect(checkPreset(copy), isNull);
  });

  test('preset copies keep ordered prompt semantics with fresh IDs', () {
    final source = Preset(
      id: 'preset',
      name: '预设',
      revision: 17,
      prompts: [
        ...standardPresetPrompts(),
        const PresetPrompt(
          id: 'custom',
          name: '自定义',
          role: PromptRole.user,
          content: '正文',
          enabled: false,
          depth: 2,
          order: 31,
          cardOverride: false,
        ),
      ],
      sampling: const SamplingParameters(
        temperature: 0.7,
        topP: 0.8,
        frequencyPenalty: -0.3,
        presencePenalty: 0.2,
        maxTokens: 2048,
      ),
      newChatPrompt: '对话标记',
      newExampleChatPrompt: '示例标记',
      squashSystemMessages: true,
    );
    final copy = duplicateResourceDraft(source) as Preset;
    final second = duplicateResourceDraft(source) as Preset;
    final sourceIds = source.prompts.map((prompt) => prompt.id).toSet();
    expect(copy.id, isNot(source.id));
    expect(copy.id, isNot(second.id));
    expect(copy.revision, 0);
    expect(copy.name, '预设 副本');
    expect(copy.prompts.map((prompt) => prompt.id).toSet().intersection(sourceIds), isEmpty);
    expect(copy.prompts.map((prompt) => prompt.id).toSet().intersection(
      second.prompts.map((prompt) => prompt.id).toSet(),
    ), isEmpty);
    expect(copy.sampling, source.sampling);
    expect(copy.newChatPrompt, source.newChatPrompt);
    expect(copy.newExampleChatPrompt, source.newExampleChatPrompt);
    expect(copy.squashSystemMessages, source.squashSystemMessages);
    for (var index = 0; index < source.prompts.length; index++) {
      final original = source.prompts[index];
      final prompt = copy.prompts[index];
      expect(prompt, PresetPrompt(
        id: prompt.id,
        name: original.name,
        slot: original.slot,
        role: original.role,
        content: original.content,
        enabled: original.enabled,
        depth: original.depth,
        order: original.order,
        cardOverride: original.cardOverride,
      ));
    }
    expect(source.revision, 17);
  });

  test('worldbook copies retain entry options but rebuild every identity', () {
    final entry = WorldbookEntry(
      id: 'entry',
      name: '词条',
      keys: const ['塔'],
      secondaryKeys: const ['钟楼'],
      content: '正文',
      sticky: 2,
      cooldown: 3,
      delay: 4,
      group: '天气',
    );
    final source = Worldbook(
      id: 'book',
      name: '世界书',
      revision: 9,
      entries: [entry, WorldbookEntry(id: 'inherited')],
    );
    final copy = duplicateResourceDraft(source) as Worldbook;
    expect(copy.id, isNot(source.id));
    expect(copy.revision, 0);
    for (var index = 0; index < source.entries.length; index++) {
      expect(copy.entries[index].id, isNot(source.entries[index].id));
      expect(copy.entries[index], source.entries[index].copyWith(id: copy.entries[index].id));
    }
    expect(copy.entries.first.sticky, 2);
    expect(copy.entries.first.cooldown, 3);
    expect(copy.entries.first.delay, 4);
    expect(source.entries.first, same(entry));
  });

  test('regex copies preserve options but never auto-enable', () {
    final source = RegexRule(
      id: 'regex',
      name: '规则',
      revision: 8,
      pattern: '/tower/g',
      replacement: r'$1',
      enabled: true,
      trimStrings: const [' ', '\n', 'x', 'x'],
      runOnEdit: true,
      literalReplacement: true,
      placements: const [RegexPlacement.worldInfo, RegexPlacement.userInput],
      scope: RegexScope.displayAndPrompt,
      macroMode: RegexMacroMode.escaped,
      minDepth: 2,
      maxDepth: 9,
    );
    final copy = duplicateResourceDraft(source) as RegexRule;
    expect(copy.id, isNot(source.id));
    expect(copy.revision, 0);
    expect(copy.enabled, isFalse);
    expect(copy.runOnEdit, isTrue);
    expect(copy.literalReplacement, isTrue);
    expect(copy.trimStrings, source.trimStrings);
    expect(copy.placements, source.placements);
    expect(copy.scope, source.scope);
    expect(copy.macroMode, source.macroMode);
    expect(copy.minDepth, 2);
    expect(copy.maxDepth, 9);

    final draft = RegexRuleDraft(copy);
    addTearDown(draft.dispose);
    draft.name.text = '仅改名称';
    expect(draft.value.trimStrings, source.trimStrings);
    expect(draft.value.runOnEdit, isTrue);
    expect(draft.value.literalReplacement, isTrue);
  });

  test('phrase copies retain exact action text and bound Unicode names', () {
    final source = QuickPhrase(
      id: 'phrase',
      name: List.filled(48, '🌙').join(),
      revision: 4,
      actionName: ' 动作 ',
      text: ' 文字\n',
    );
    final copy = duplicateResourceDraft(source) as QuickPhrase;
    expect(copy.id, isNot(source.id));
    expect(ResourceCatalogLimits.validId(copy.id), isTrue);
    expect(copy.revision, 0);
    expect(ResourceCatalogLimits.validLabel(copy.name, ResourceCatalogLimits.name), isTrue);
    expect(copy.name.endsWith(' 副本'), isTrue);
    expect(copy.name.runes, isNot(contains(0xfffd)));
    expect(copy.actionName, source.actionName);
    expect(copy.text, source.text);
  });
}
