// 生成首次启动默认的原生预设、世界书与正则起始包，确保开箱即用。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/preset_rules.dart';
import 'resource_catalog_mapper.dart';

/// 仅构建 Nyx 原创的轻量默认资源；不在源码或安装包中携带第三方受限文本。
abstract final class NyxDefaultResources {
  static const defaultPresetId = 'nyx_default_preset_v1';
  static const defaultWorldbookId = 'nyx_default_worldbook_v1';
  static const defaultThinkRegexId = 'nyx_default_regex_think_v1';
  static const defaultBlankLineRegexId = 'nyx_default_regex_spacing_v1';

  /// 为全新空目录提供可立即开启对话的一套默认预设、世界书与显示清洗正则。
  static List<CatalogResource> starterDrafts() => [
    _starterPreset(),
    _starterWorldbook(),
    ..._starterRegexRules(),
  ];

  /// 当目录完全为空且尚未初始化时，注入起始资源并设默认预设为全局默认。
  static Future<ResourceCatalogSnapshot?> seedIfEmpty(
    Future<ResourceCatalogSnapshot> Function() load,
    Future<ResourceCatalogSnapshot> Function(
      List<CatalogResource> drafts, {
      required int expectedRevision,
    })
    append,
    Future<ResourceCatalogSnapshot> Function(
      String? id, {
      required int expectedRevision,
    })
    setDefaultPreset,
  ) async {
    final current = await load();
    if (current.presets.isNotEmpty ||
        current.worldbooks.isNotEmpty ||
        current.regexRules.isNotEmpty ||
        current.quickPhrases.isNotEmpty) {
      return null;
    }
    var updated = await append(
      starterDrafts(),
      expectedRevision: current.revision,
    );
    if (updated.defaultPresetId == null &&
        updated.presets.any((preset) => preset.id == defaultPresetId)) {
      updated = await setDefaultPreset(
        defaultPresetId,
        expectedRevision: updated.revision,
      );
    }
    return updated;
  }

  static Preset _starterPreset() {
    final preset = Preset(
      id: defaultPresetId,
      name: 'Nyx 标准叙事预设',
      prompts: const [
        PresetPrompt(
          id: 'nyx_main',
          name: '主叙事指令',
          slot: PresetSlot.main,
          content:
              '你是 {{char}}，正在与 {{user}} 进行沉浸式对话或故事演绎。请紧扣角色性格、当下场景与已激活设定自然回应，只描写 {{char}} 与环境的动态，不越俎代庖替代 {{user}} 的台词或决定。',
        ),
        PresetPrompt(
          id: 'nyx_lore_before',
          name: '世界书（角色前）',
          slot: PresetSlot.loreBefore,
        ),
        PresetPrompt(
          id: 'nyx_persona',
          name: '用户人设',
          slot: PresetSlot.persona,
        ),
        PresetPrompt(
          id: 'nyx_desc',
          name: '角色设定',
          slot: PresetSlot.description,
        ),
        PresetPrompt(
          id: 'nyx_personality',
          name: '性格特征',
          slot: PresetSlot.personality,
        ),
        PresetPrompt(
          id: 'nyx_scenario',
          name: '当前场景',
          slot: PresetSlot.scenario,
        ),
        PresetPrompt(
          id: 'nyx_lore_after',
          name: '世界书（角色后）',
          slot: PresetSlot.loreAfter,
        ),
        PresetPrompt(
          id: 'nyx_examples',
          name: '示例对话',
          slot: PresetSlot.examples,
        ),
        PresetPrompt(
          id: 'nyx_history',
          name: '历史对话',
          slot: PresetSlot.history,
        ),
        PresetPrompt(
          id: 'nyx_post_history',
          name: '文风与视角约束',
          slot: PresetSlot.postHistory,
          content: '保持自然流畅的中文叙事节奏，对话与动作描写比例均衡，避免空洞总结或机械重复。',
        ),
      ],
      sampling: const SamplingParameters(
        temperature: 0.9,
        topP: 0.95,
        maxTokens: 2048,
      ),
      newChatPrompt: defaultNewChatPrompt,
      newExampleChatPrompt: defaultNewExampleChatPrompt,
      squashSystemMessages: true,
    );
    ResourceCatalogMapper.validateResource(preset);
    return preset;
  }

  static Worldbook _starterWorldbook() {
    final book = Worldbook(
      id: defaultWorldbookId,
      name: '通用对话与叙事准则',
      entries: [
        WorldbookEntry(
          id: 'nyx_wb_consistency',
          name: '连续性与细节约束',
          constant: true,
          position: WorldbookPosition.beforeCharacter,
          order: 100,
          role: PromptRole.system,
          content: '优先承接前文时间线、物品持有状态与人物关系，避免前后设定矛盾。',
        ),
      ],
    );
    ResourceCatalogMapper.validateResource(book);
    return book;
  }

  static List<RegexRule> _starterRegexRules() {
    final rules = [
      RegexRule(
        id: defaultThinkRegexId,
        name: '隐藏思维链标签（仅显示与下游清洗）',
        pattern:
            r'/(?:^[\s\S]*?<\/(?:think|thinking|thought)>|<(?:think|thinking|thought)>[\s\S]*?<\/(?:think|thinking|thought)>)\s*/gi',
        replacement: '',
        scriptPlacements: const [RegexScriptPlacement.aiOutput],
        scriptType: RegexScriptType.global,
        scope: RegexScope.displayAndPrompt,
        enabled: true,
      ),
      RegexRule(
        id: defaultBlankLineRegexId,
        name: '整理多余连续空行',
        pattern: r'/\n{3,}/g',
        replacement: '\n\n',
        scriptPlacements: const [RegexScriptPlacement.aiOutput],
        scriptType: RegexScriptType.global,
        scope: RegexScope.display,
        enabled: true,
      ),
    ];
    for (final rule in rules) {
      ResourceCatalogMapper.validateResource(rule);
    }
    return rules;
  }
}
