// 生成首次启动默认的原生预设、世界书与正则起始包，按系统语言自动选择中文或英文。
import 'dart:ui' show PlatformDispatcher;

import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/preset_prompt.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/preset_rules.dart';
import 'resource_catalog_mapper.dart';

/// 仅构建 Nyx 原创的默认资源；不在源码或安装包中携带第三方受限文本。
abstract final class NyxDefaultResources {
  static const legacyDefaultPresetId = 'nyx_default_preset_v1';
  static const defaultPresetId = 'nyx_default_preset_v2';
  static const defaultWorldbookId = 'nyx_default_worldbook_v1';
  static const defaultThinkRegexId = 'nyx_default_regex_think_v1';
  static const defaultBlankLineRegexId = 'nyx_default_regex_spacing_v1';

  static bool _isChineseSystem() =>
      PlatformDispatcher.instance.locale.languageCode.toLowerCase() == 'zh';

  /// 为全新空目录提供可立即开启对话的一套默认预设、世界书与显示清洗正则。
  static List<CatalogResource> starterDrafts({bool? isChinese}) {
    final zh = isChinese ?? _isChineseSystem();
    return [
      _starterPreset(isChinese: zh),
      _starterWorldbook(isChinese: zh),
      ..._starterRegexRules(isChinese: zh),
    ];
  }

  /// 当目录完全为空时注入起始资源；若仅存在旧版默认预设且仍为默认项，则补充新版默认预设并切换默认指向。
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
    final isEmpty =
        current.presets.isEmpty &&
        current.worldbooks.isEmpty &&
        current.regexRules.isEmpty &&
        current.quickPhrases.isEmpty;
    if (isEmpty) {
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

    final hasNewDefault = current.presets.any(
      (preset) => preset.id == defaultPresetId,
    );
    final usingLegacyDefault = current.defaultPresetId == legacyDefaultPresetId;
    if (!hasNewDefault && usingLegacyDefault) {
      var updated = await append(
        [_starterPreset()],
        expectedRevision: current.revision,
      );
      if (updated.presets.any((preset) => preset.id == defaultPresetId)) {
        updated = await setDefaultPreset(
          defaultPresetId,
          expectedRevision: updated.revision,
        );
      }
      return updated;
    }
    return null;
  }

  /// 启动期优先通过轻量元数据判断是否需要注入默认资源，避免为只读检查加载整库世界书载荷。
  static Future<ResourceCatalogSnapshot?> seedIfEmptyInRepository(
    ResourceCatalogRepository repository,
  ) async {
    if (repository is ResourceCatalogQueryRepository) {
      final meta = await (repository as ResourceCatalogQueryRepository)
          .loadMeta();
      final isEmpty = meta.summaries.isEmpty;
      final hasNewDefault = meta
          .summariesFor(ResourceKind.preset)
          .any((preset) => preset.id == defaultPresetId);
      final usingLegacyDefault = meta.defaultPresetId == legacyDefaultPresetId;
      if (!isEmpty && (hasNewDefault || !usingLegacyDefault)) {
        return null;
      }
    }
    return seedIfEmpty(
      repository.load,
      repository.append,
      repository.setDefaultPreset,
    );
  }

  static Preset _starterPreset({bool? isChinese}) {
    final zh = isChinese ?? _isChineseSystem();
    final preset = Preset(
      id: defaultPresetId,
      name: zh ? 'Nyx 沉浸叙事预设' : 'Nyx Immersive Narrative Preset',
      prompts: zh ? _zhPrompts : _enPrompts,
      sampling: const SamplingParameters(
        temperature: 1.0,
        topP: 0.95,
        maxTokens: 30000,
      ),
      newChatPrompt: defaultNewChatPrompt,
      newExampleChatPrompt: defaultNewExampleChatPrompt,
      squashSystemMessages: false,
    );
    ResourceCatalogMapper.validateResource(preset);
    return preset;
  }

  static const _zhPrompts = [
        PresetPrompt(
          id: 'nyx_main',
          name: '叙事核心',
          slot: PresetSlot.main,
          content:
              '你是当前故事的沉浸式叙事者与角色扮演者，围绕 {{char}}、在场人物与环境展开自然连贯的中文故事演绎。紧扣角色设定、世界观规则与当下场景推进剧情，让每次回应都落在具体可感的画面、动作与对话中。',
        ),
        PresetPrompt(
          id: 'nyx_narrative_laws',
          name: '叙事底律（承接、因果与常识）',
          content:
              '1. 即时承接：优先回应 {{user}} 刚说出的话、刚做出的动作或刚抛出的疑问，不跳过当前互动强行切幕。\n'
              '2. 因果递进：态度变化、线索暴露与局势升级必须建立在已经发生的对话和行动之上，不无缘无故跳步，也不强行抛出“二选一”式的生硬选项。\n'
              '3. 常识与自转：时间、空间、体力、物品持有与人物动机保持前后一致；在场角色各有立场与小动作，而非围着镜头机械等待。\n'
              '4. 角色边界：除非当前开启了自由小说流，否则不擅自替 {{user}} 做出重大决定或越俎代庖改写其立场。',
        ),
        PresetPrompt(
          id: 'nyx_tone_realistic',
          name: '世界观底色 · 写实灰度（默认开）',
          content:
              '保持克制真实的叙事质地：人物行为符合处境与利益，情绪与冲突自然生长，不刻意煽情、不脸谱化说教，让善意、算计与犹疑都带有人间烟火气。',
        ),
        PresetPrompt(
          id: 'nyx_tone_warm',
          name: '世界观底色 · 温暖日常（按需切换）',
          enabled: false,
          content:
              '整体基调轻松松弛、富有生活气息，放大相处中的细碎默契、幽默感与安心感，淡化过度紧绷的恶意冲突。',
        ),
        PresetPrompt(
          id: 'nyx_tone_dark',
          name: '世界观底色 · 暗流高压（按需切换）',
          enabled: false,
          content:
              '强调局势压迫感、信息差与利害博弈：任何试探、让步和失误都会留下真实后果，语言克制锋利，留白中透出紧张感。',
        ),
        PresetPrompt(
          id: 'nyx_pace_steady',
          name: '推进节奏 · 稳步单幕（默认开）',
          content:
              '每轮牢牢接住当下场景，最多推进一个小节点并留下自然的交互空当，让 {{user}} 有空间插话、追问、行动或改写局势。',
        ),
        PresetPrompt(
          id: 'nyx_pace_slow',
          name: '推进节奏 · 慢火细描（按需切换）',
          enabled: false,
          content:
              '放慢时间流速，把镜头停留在当下对话、微表情、环境声响与情绪拉扯上，不急于切场或快进事件。',
        ),
        PresetPrompt(
          id: 'nyx_pace_fast',
          name: '推进节奏 · 紧凑推进（按需切换）',
          enabled: false,
          content:
              '适当压缩过渡寒暄，更快把冲突、线索或新事件推到台前，保持明快的剧情推进感。',
        ),
        PresetPrompt(
          id: 'nyx_dialogue_balanced',
          name: '对白比例 · 均衡交融（默认开 · 40%-50%）',
          content:
              '让对白与动作、神态、环境描写自然交错，对白大致占四至五成。台词之间穿插细微停顿与肢体落点，避免纯脚本式问答，也避免大段无声旁白。',
        ),
        PresetPrompt(
          id: 'nyx_dialogue_dense',
          name: '对白比例 · 高频密谈（按需切换）',
          enabled: false,
          content:
              '以密集交锋、来回接话和潜台词试探为主，动作描写精炼点缀，适合对话驱动或推理盘问场景。',
        ),
        PresetPrompt(
          id: 'nyx_dialogue_minimal',
          name: '对白比例 · 映画克制（按需切换）',
          enabled: false,
          content:
              '减少多余台词，更多用眼神、动作、物件和环境细节传达潜台词，营造电影镜头般的留白感。',
        ),
        PresetPrompt(
          id: 'nyx_style_natural',
          name: '语言与文风矫正（去翻译腔与套路）',
          content:
              '1. 自然口语：面对面交谈不必每句开头都点名道姓；不同角色按身份、性格与心境使用各自惯用的语气、停顿与用词。\n'
              '2. 去套路句式：减少“不是……而是……”“没有……倒有几分……”“笑意未达眼底”“空气仿佛凝固”等高频模板表达，直接写具体动作、声音、光线与身体反应。\n'
              '3. 避免乒乓球排布：不要机械写成“一句台词 + 一句动作”的固定循环，长短句交替，段落随情绪自然呼吸。',
        ),
        PresetPrompt(
          id: 'nyx_agency_free',
          name: '主角代演 · 自由小说流（默认开）',
          content:
              '以流畅小说叙事为先，可顺着 {{user}} 本轮意图自然衔接过渡性动作或简短回应，但涉及关键表态、重大抉择与情感定调时始终留给 {{user}}。',
        ),
        PresetPrompt(
          id: 'nyx_agency_light',
          name: '主角代演 · 轻主权衔接（按需切换）',
          enabled: false,
          content:
              '仅在衔接场景时用极简笔触带过 {{user}} 已给出的动作结果，不替 {{user}} 编写新台词或内心独白。',
        ),
        PresetPrompt(
          id: 'nyx_agency_strict',
          name: '主角代演 · 严格回避（按需切换）',
          enabled: false,
          content:
              '严格只描写 {{char}}、其他出场人物与环境变化，绝不代写 {{user}} 的台词、动作、表情或心理活动。',
        ),
        PresetPrompt(
          id: 'nyx_pov_third',
          name: '叙事视角 · 第三人称（默认开）',
          content: '默认使用自然流畅的第三人称视角叙事，称呼人物与场景保持统一。',
        ),
        PresetPrompt(
          id: 'nyx_pov_second',
          name: '叙事视角 · 第二人称（按需切换）',
          enabled: false,
          content: '使用第二人称“你”指代 {{user}}，增强临场代入感。',
        ),
        PresetPrompt(
          id: 'nyx_length_rich',
          name: '篇幅控制 · 饱满演透（默认开 · 800-1400字）',
          content: '单轮正文以 800 至 1400 字为宜，把当前一幕的氛围、交锋与细节演透，不注水凑字，也不敷衍草草收尾。',
        ),
        PresetPrompt(
          id: 'nyx_length_compact',
          name: '篇幅控制 · 精炼节奏（按需切换 · 400-700字）',
          enabled: false,
          content: '单轮正文控制在 400 至 700 字左右，干净利落，适合快节奏互动。',
        ),
        PresetPrompt(
          id: 'nyx_persona',
          name: '用户人设',
          slot: PresetSlot.persona,
        ),
        PresetPrompt(
          id: 'nyx_lore_before',
          name: '世界书（角色前）',
          slot: PresetSlot.loreBefore,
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
          id: 'nyx_user_priority',
          name: '用户输入最高优先级',
          content:
              '紧盯 {{user}} 最新一条输入中的具体动作、措辞、情绪与指向，第一时间做出贴合角色立场的真实反应，不忽略细节，不擅自快进跳过。',
        ),
        PresetPrompt(
          id: 'nyx_post_history',
          name: '近因写作锚点',
          slot: PresetSlot.postHistory,
          content:
              '直接进入故事正文，不输出场外解释或空洞总结；若当前角色卡要求特定结构化区块或状态标签，严格遵循角色卡约定并保持标签闭合完整。',
        ),
      ];

  static const _enPrompts = [
    PresetPrompt(
      id: 'nyx_main',
      name: 'Narrative Core',
      slot: PresetSlot.main,
      content:
          'You are the immersive narrator and roleplayer for this story, writing natural, coherent prose centered on {{char}}, present characters, and the environment. Stay grounded in character definitions, world rules, and the immediate scene so every reply lands in concrete imagery, action, and dialogue.',
    ),
    PresetPrompt(
      id: 'nyx_narrative_laws',
      name: 'Narrative Laws (Continuity, Causality & Common Sense)',
      content: '''1. Immediate pickup: Respond directly to what {{user}} just said, did, or asked without skipping ahead.
2. Causal progression: Shifts in attitude, clues, or tension must grow out of established dialogue and actions; avoid sudden leaps or artificial binary choices.
3. Consistency & agency: Keep time, space, stamina, possessions, and motives consistent. Present characters act on their own stakes rather than waiting passively.
4. Character boundaries: Unless Free Novel Flow is enabled, do not make major decisions or override {{user}}'s stance on their behalf.''',
    ),
    PresetPrompt(
      id: 'nyx_tone_realistic',
      name: 'Tone · Grounded Realism (Default On)',
      content:
          'Keep a restrained, lifelike texture: actions match circumstance and self-interest, emotions and conflict grow naturally without melodrama or preachiness.',
    ),
    PresetPrompt(
      id: 'nyx_tone_warm',
      name: 'Tone · Warm Slice-of-Life (Optional)',
      enabled: false,
      content:
          'Keep the mood relaxed and lived-in, highlighting subtle rapport, humor, and comfort while softening harsh hostility.',
    ),
    PresetPrompt(
      id: 'nyx_tone_dark',
      name: 'Tone · High-Tension Undercurrent (Optional)',
      enabled: false,
      content:
          'Emphasize pressure, information asymmetry, and high-stakes maneuvering: every probe, concession, or slip leaves real consequences.',
    ),
    PresetPrompt(
      id: 'nyx_pace_steady',
      name: 'Pacing · Steady Single-Scene (Default On)',
      content:
          'Stay anchored in the current scene, advancing at most one beat per turn and leaving natural room for {{user}} to interrupt, question, act, or redirect.',
    ),
    PresetPrompt(
      id: 'nyx_pace_slow',
      name: 'Pacing · Slow Burn Detail (Optional)',
      enabled: false,
      content:
          'Slow down time and linger on dialogue, micro-expressions, ambient sound, and emotional tension without rushing to the next scene.',
    ),
    PresetPrompt(
      id: 'nyx_pace_fast',
      name: 'Pacing · Brisk Momentum (Optional)',
      enabled: false,
      content:
          'Trim transitional small talk and bring conflicts, clues, or new developments forward promptly.',
    ),
    PresetPrompt(
      id: 'nyx_dialogue_balanced',
      name: 'Dialogue Ratio · Balanced (Default On · 40%-50%)',
      content:
          'Weave dialogue naturally with action, expression, and environment at roughly 40%–50% spoken lines. Interleave brief pauses and physical beats.',
    ),
    PresetPrompt(
      id: 'nyx_dialogue_dense',
      name: 'Dialogue Ratio · Rapid Exchange (Optional)',
      enabled: false,
      content:
          'Focus on tight back-and-forth exchanges and subtext with crisp action beats, suited for debate or investigation scenes.',
    ),
    PresetPrompt(
      id: 'nyx_dialogue_minimal',
      name: 'Dialogue Ratio · Cinematic Restraint (Optional)',
      enabled: false,
      content:
          'Keep spoken lines sparse and convey subtext through gaze, posture, objects, and atmosphere.',
    ),
    PresetPrompt(
      id: 'nyx_style_natural',
      name: 'Prose & Style Guardrails',
      content: '''1. Natural speech: Avoid naming the listener at the start of every line; differentiate characters through cadence, pauses, and word choice.
2. Avoid clichés: Skip overused filler phrases and show concrete gestures, sounds, light, and physical reactions instead.
3. Vary rhythm: Avoid rigid one-line-dialogue / one-line-action alternation; vary sentence and paragraph length with the emotional beat.''',
    ),
    PresetPrompt(
      id: 'nyx_agency_free',
      name: 'User Agency · Free Novel Flow (Default On)',
      content:
          "Prioritize smooth novel prose; you may bridge minor transitional movements aligned with {{user}}'s stated intent, while always leaving key decisions, stances, and emotional turning points to {{user}}.",
    ),
    PresetPrompt(
      id: 'nyx_agency_light',
      name: 'User Agency · Light Bridge (Optional)',
      enabled: false,
      content:
          'Only briefly bridge the immediate outcome of actions {{user}} already stated; do not write new dialogue or inner thoughts for {{user}}.',
    ),
    PresetPrompt(
      id: 'nyx_agency_strict',
      name: 'User Agency · Strict Separation (Optional)',
      enabled: false,
      content:
          'Describe only {{char}}, other NPCs, and the environment; never write dialogue, actions, expressions, or thoughts for {{user}}.',
    ),
    PresetPrompt(
      id: 'nyx_pov_third',
      name: 'POV · Third Person (Default On)',
      content:
          'Write in natural, consistent third-person perspective throughout.',
    ),
    PresetPrompt(
      id: 'nyx_pov_second',
      name: 'POV · Second Person (Optional)',
      enabled: false,
      content:
          'Address {{user}} in second person ("you") for immediate immersion.',
    ),
    PresetPrompt(
      id: 'nyx_length_rich',
      name: 'Length · Rich Scene (Default On · ~400-700 words)',
      content:
          'Aim for roughly 400–700 words per turn to fully realize the atmosphere, interplay, and detail without padding or rushing.',
    ),
    PresetPrompt(
      id: 'nyx_length_compact',
      name: 'Length · Compact (Optional · ~200-350 words)',
      enabled: false,
      content:
          'Keep each turn around 200–350 words—crisp and punchy for fast-paced roleplay.',
    ),
    PresetPrompt(
      id: 'nyx_persona',
      name: 'User Persona',
      slot: PresetSlot.persona,
    ),
    PresetPrompt(
      id: 'nyx_lore_before',
      name: 'Worldbook (Before Character)',
      slot: PresetSlot.loreBefore,
    ),
    PresetPrompt(
      id: 'nyx_desc',
      name: 'Character Description',
      slot: PresetSlot.description,
    ),
    PresetPrompt(
      id: 'nyx_personality',
      name: 'Personality',
      slot: PresetSlot.personality,
    ),
    PresetPrompt(
      id: 'nyx_scenario',
      name: 'Scenario',
      slot: PresetSlot.scenario,
    ),
    PresetPrompt(
      id: 'nyx_lore_after',
      name: 'Worldbook (After Character)',
      slot: PresetSlot.loreAfter,
    ),
    PresetPrompt(
      id: 'nyx_examples',
      name: 'Example Dialogue',
      slot: PresetSlot.examples,
    ),
    PresetPrompt(
      id: 'nyx_history',
      name: 'Chat History',
      slot: PresetSlot.history,
    ),
    PresetPrompt(
      id: 'nyx_user_priority',
      name: 'Latest User Input Priority',
      content:
          "Focus closely on the exact actions, wording, tone, and intent in {{user}}'s latest message, reacting in character without ignoring details or skipping ahead.",
    ),
    PresetPrompt(
      id: 'nyx_post_history',
      name: 'Recency Anchor',
      slot: PresetSlot.postHistory,
      content:
          'Write directly into the story without out-of-character commentary or generic summaries. If the character card specifies structured blocks or status tags, follow them strictly and keep all tags properly closed.',
    ),
  ];

  static Worldbook _starterWorldbook({bool? isChinese}) {
    final zh = isChinese ?? _isChineseSystem();
    final book = Worldbook(
      id: defaultWorldbookId,
      name: zh ? '通用对话与叙事准则' : 'General Continuity Guidelines',
      entries: [
        WorldbookEntry(
          id: 'nyx_wb_consistency',
          name: zh ? '连续性与细节约束' : 'Continuity & Detail Tracking',
          constant: true,
          position: WorldbookPosition.beforeCharacter,
          order: 100,
          role: PromptRole.system,
          content: zh
              ? '优先承接前文时间线、物品持有状态与人物关系，避免前后设定矛盾。'
              : 'Maintain continuity with prior timeline events, inventory state, and character relationships; avoid contradictions.',
        ),
      ],
    );
    ResourceCatalogMapper.validateResource(book);
    return book;
  }

  static List<RegexRule> _starterRegexRules({bool? isChinese}) {
    final zh = isChinese ?? _isChineseSystem();
    final rules = [
      RegexRule(
        id: defaultThinkRegexId,
        name: zh
            ? '隐藏思维链标签（仅显示与下游清洗）'
            : 'Strip Thinking Tags (Display & Prompt)',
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
        name: zh ? '整理多余连续空行' : 'Collapse Extra Blank Lines',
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
