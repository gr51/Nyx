// 验证复制资源仅重建身份与名称，保留提示词、世界书、正则和快捷短语的完整语义。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_drafts.dart';

void main() {
  test('preset copies keep prompt order and semantics with fresh IDs', () {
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
    final originalIds = source.prompts.map((prompt) => prompt.id).toSet();
    expect(copy.id, isNot(source.id));
    expect(copy.id, isNot(second.id));
    expect(copy.revision, 0);
    expect(copy.name, '预设 副本');
    expect(copy.prompts.map((prompt) => prompt.id).toSet().length,
        source.prompts.length);
    expect(copy.prompts.any((prompt) => originalIds.contains(prompt.id)),
        isFalse);
    expect(copy.prompts.map((prompt) => prompt.id).toSet().intersection(
        second.prompts.map((prompt) => prompt.id).toSet()), isEmpty);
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
    expect(source.prompts.last.id, 'custom');
  });

  test('worldbook copies retain every entry option but no entry identity', () {
    final entry = WorldbookEntry(
      id: 'entry',
      name: '词条',
      keys: const ['Key'],
      secondaryKeys: const ['Other'],
      logic: WorldbookKeyLogic.notAll,
      content: '正文',
      constant: true,
      enabled: false,
      order: 32,
      position: WorldbookPosition.atDepth,
      depth: 3,
      role: PromptRole.assistant,
      probability: 41,
      caseSensitive: true,
      matchWholeWords: false,
      scanDepth: 9,
      excludeRecursion: true,
      preventRecursion: true,
      delayUntilRecursion: true,
      ignoreBudget: true,
      group: '甲,乙',
      groupOverride: true,
      groupWeight: 23,
    );
    final source = Worldbook(
      id: 'book', name: '世界书', revision: 5,
      entries: [entry, WorldbookEntry(id: 'inherited')],
    );
    final copy = duplicateResourceDraft(source) as Worldbook;
    expect(copy.id, isNot(source.id));
    expect(copy.revision, 0);
    expect(copy.entries.map((value) => value.id).toSet().length, 2);
    for (var index = 0; index < source.entries.length; index++) {
      expect(copy.entries[index].id, isNot(source.entries[index].id));
      expect(copy.entries[index],
          source.entries[index].copyWith(id: copy.entries[index].id));
    }
    expect(source.entries.first, same(entry));
  });

  test('regex copies keep literal replacement and all execution options', () {
    final source = RegexRule(
      id: 'rule', name: '正则', revision: 23,
      pattern: '/(cat)/gi', replacement: r'$1 {{match}}',
      trimStrings: const [' ', 'a\nb', ' '],
      placements: const [RegexPlacement.worldInfo, RegexPlacement.userInput],
      scope: RegexScope.displayAndPrompt,
      enabled: false,
      runOnEdit: true,
      literalReplacement: true,
      macroMode: RegexMacroMode.escaped,
      minDepth: 2,
      maxDepth: 9,
    );
    final copy = duplicateResourceDraft(source) as RegexRule;
    expect(copy.id, isNot(source.id));
    expect(copy.revision, 0);
    expect(copy, RegexRule(
      id: copy.id, name: '正则 副本',
      pattern: source.pattern, replacement: source.replacement,
      trimStrings: source.trimStrings, placements: source.placements,
      scope: source.scope, enabled: source.enabled, runOnEdit: source.runOnEdit,
      literalReplacement: source.literalReplacement,
      macroMode: source.macroMode,
      minDepth: source.minDepth, maxDepth: source.maxDepth,
    ));
    final unbounded = duplicateResourceDraft(source.copyWith(
      minDepth: () => null, maxDepth: () => null,
    )) as RegexRule;
    expect(unbounded.minDepth, isNull);
    expect(unbounded.maxDepth, isNull);
  });

  test('phrase copies retain action and text and bound long Unicode names', () {
    final source = QuickPhrase(
      id: 'phrase', name: List.filled(48, '🌙').join(), revision: 4,
      actionName: ' 动作 ', text: ' 文字\n',
    );
    final copy = duplicateResourceDraft(source) as QuickPhrase;
    expect(copy.id, isNot(source.id));
    expect(ResourceCatalogLimits.validId(copy.id), isTrue);
    expect(copy.revision, 0);
    expect(ResourceCatalogLimits.validLabel(copy.name, ResourceCatalogLimits.name),
        isTrue);
    expect(copy.name.endsWith(' 副本'), isTrue);
    expect(String.fromCharCodes(copy.name.runes), copy.name);
    expect(copy.name.runes, isNot(contains(0xfffd)));
    expect(copy.actionName, source.actionName);
    expect(copy.text, source.text);
  });
}
