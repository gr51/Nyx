// 验证资源解析、重试钉选与重新生成刷新，以及世界书计时回滚和消息正则边界。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/preset_fixtures.dart';

const _card = CharacterCard(
  id: 'resource-card',
  name: '角色',
  description: '角色指令',
  tags: [],
  openingMessage: '开场',
);
final _preset = presetWithMain('preset-a', '合成系统指令', name: '预设', revision: 1)
    .copyWith(
      sampling: const SamplingParameters(temperature: 0.7, maxTokens: 300),
    );
ResourceCatalogSnapshot _catalog({int revision = 1}) => ResourceCatalogSnapshot(
  revision: revision,
  defaultPresetId: _preset.id,
  presets: [_preset.withRevision(revision)],
  worldbooks: [
    Worldbook(
      id: 'book-a',
      name: '世界书',
      revision: 1,
      entries: [
        WorldbookEntry(id: 'entry-a', keys: ['dock'], content: '合成码头资料'),
      ],
    ),
  ],
  regexRules: [
    RegexRule(
      id: 'rule-a',
      name: '规则',
      pattern: '/dock/g',
      replacement: 'pier',
      placements: const [RegexPlacement.userInput],
      scope: RegexScope.prompt,
      revision: 1,
    ),
  ],
);

/// The catalog with [rules] in place of its own, all of them chosen.
ResourceCatalogSnapshot _withRules(List<RegexRule> rules) =>
    ResourceCatalogSnapshot(
      revision: 1,
      defaultPresetId: _preset.id,
      presets: [_preset],
      regexRules: rules,
    );

RegexRule _kept(
  String id,
  String pattern,
  String replacement,
  RegexPlacement placement, {
  RegexScope scope = RegexScope.message,
}) => RegexRule(
  id: id,
  name: id,
  revision: 1,
  pattern: pattern,
  replacement: replacement,
  placements: [placement],
  scope: scope,
);

Future<void> _tick() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository storage;
  late MemoryResourceCatalogRepository resources;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'provider-a',
            name: '合成',
            baseUrl: 'https://example.invalid/v1',
            apiKey: 'synthetic-resource-test-key',
            modelIds: const ['model-a'],
          ),
        ],
        currentTarget: const DirectModelTarget(
          ModelReference(providerId: 'provider-a', modelId: 'model-a'),
        ),
      );
    transport = MemoryChatGenerationRepository();
    storage = MemoryChatSessionRepository();
    resources = MemoryResourceCatalogRepository(_catalog());
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      resources: resources,
      regexMatcher: InlineRegexMatcher(),
      initialCharacter: _card,
    );
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  test('预设编排请求并带上采样参数，资源只进入请求副本，原文和目录不变', () async {
    model.setResources(
      model.captureSettings()!,
      ChatResourceSelection(worldbookIds: ['book-a'], regexRuleIds: ['rule-a']),
    );
    model.setDraft('dock');
    model.send(model.draft);
    await _tick();
    final sent = transport.calls.single;
    expect(sent.messages.first.content, contains('角色指令'));
    expect(sent.messages.first.content, contains('合成系统指令'));
    expect(sent.messages.first.content, contains('合成码头资料'));
    expect(sent.messages.last.content, 'pier');
    expect(
      sent.sampling,
      const SamplingParameters(temperature: 0.7, maxTokens: 300),
    );
    expect(model.turns.single.userText, 'dock');
    expect(model.turns.single.resourcePins!.map((p) => p.id), [
      'preset-a',
      'book-a',
      'rule-a',
    ]);
    expect(storage.records[model.sessionId]!.turns.single.userText, 'dock');
    expect(resources.catalog.defaultPresetId, 'preset-a');
    expect(connections.saveAttempts, 0);
    model.stop();
  });

  test('新会话默认使用角色卡自带的世界书，目录里没有时照常发送', () async {
    const lore = CharacterCard(
      id: 'lore-card',
      name: '带书角色',
      description: '角色指令',
      tags: [],
      openingMessage: '开场',
      hasLorebook: true,
    );
    // A card without a worldbook refers to none.
    expect(model.currentSession!.resources.characterWorldbookId, isNull);

    model.newSession(lore);
    expect(
      model.currentSession!.resources,
      ChatResourceSelection(characterWorldbookId: 'lore-lore-card'),
    );
    model.send('第一句');
    await _tick();
    expect(model.failure, isNull);
    expect(model.turns.single.resourcePins!.map((pin) => pin.id), ['preset-a']);
    model.stop();

    resources.catalog = ResourceCatalogSnapshot(
      revision: 2,
      worldbooks: [
        Worldbook(
          id: 'lore-lore-card',
          name: '带书角色 的世界书',
          revision: 2,
          entries: [
            WorldbookEntry(id: 'own', content: '自带的设定', constant: true),
          ],
        ),
      ],
    );
    model.send('第二句');
    await _tick();
    expect(
      transport.calls.last.messages.map((message) => message.content).join(),
      contains('自带的设定'),
    );
    expect(model.turns.last.resourcePins!.map((pin) => pin.id), [
      'lore-lore-card',
    ]);
    model.stop();

    // Turning it off is this conversation's own choice, and is kept.
    final token = model.captureSettings()!;
    model.setResources(
      token,
      model.currentSession!.resources.withCharacterWorldbook(null),
    );
    await model.flush();
    expect(
      storage.records[token.sessionId]!.resources.characterWorldbookId,
      isNull,
    );
  });

  test('新会话绑定启用的角色正则并改写开场标签，跳过停用规则', () async {
    final id = characterRegexRuleId('scoped-card', 0)!;
    resources.catalog = _withRules([
      RegexRule(
        id: id,
        name: '卡片标签',
        pattern: r'/<PHONE>(.*?)<\/PHONE>/g',
        replacement: r'$1',
        placements: const [RegexPlacement.aiOutput],
        scope: RegexScope.display,
        scriptType: RegexScriptType.scoped,
        revision: 1,
      ),
      RegexRule(
        id: characterRegexRuleId('scoped-card', 1)!,
        name: '已停用',
        pattern: '/secret/g',
        replacement: '',
        placements: const [RegexPlacement.aiOutput],
        scope: RegexScope.display,
        scriptType: RegexScriptType.scoped,
        enabled: false,
        revision: 1,
      ),
    ]);
    final card = CharacterCard(
      id: 'scoped-card',
      name: '带卡片正则',
      description: '',
      tags: const [],
      openingMessage: '<PHONE>13800138000</PHONE>',
      hasEmbeddedScripts: true,
    );
    await model.newSession(card);
    expect(model.currentSession!.resources.regexRuleIds, [id]);

    final display = ChatDisplayText(
      resources: resources,
      matcher: InlineRegexMatcher(),
    );
    addTearDown(display.dispose);
    final sessionId = model.currentSession!.id;
    display.show(
      chatDisplayLines(
        sessionId: sessionId,
        opening: model.opening,
        turns: model.turns,
      ),
      ruleIds: model.currentSession!.resources.regexRuleIds,
      macros: () => MacroContext(charName: card.name),
    );
    await _tick();
    expect(
      display.of(ChatDisplayText.openingKey(sessionId), card.openingMessage),
      '13800138000',
    );
  });

  test('新会话按源卡索引绑定规则，不继承目录补导入顺序', () async {
    RegexRule rule(String character, int index) => RegexRule(
      id: characterRegexRuleId(character, index)!,
      name: '规则 $index',
      pattern: '/x/g',
      replacement: '$index',
      placements: const [RegexPlacement.aiOutput],
      scope: RegexScope.display,
      scriptType: RegexScriptType.scoped,
      revision: 1,
    );
    resources.catalog = _withRules([
      rule('ordered-card', 2),
      rule('ordered-card', 0),
      rule('different-card', 0),
      rule('ordered-card', 1),
    ]);
    await model.newSession(
      const CharacterCard(
        id: 'ordered-card',
        name: '有序卡片',
        description: '',
        tags: [],
        openingMessage: 'x',
        hasEmbeddedScripts: true,
      ),
    );
    expect(model.currentSession!.resources.regexRuleIds, [
      for (var index = 0; index < 3; index++)
        characterRegexRuleId('ordered-card', index),
    ]);
    final token = model.captureSettings()!;
    final selected = model.currentSession!.resources.withIds(
      ResourceKind.regex,
      [characterRegexRuleId('ordered-card', 2)!],
    );
    model.setResources(token, selected);
    await model.flush();
    await model.newSession();
    model.openSession(token.sessionId);
    expect(model.currentSession!.resources.regexRuleIds, selected.regexRuleIds);
  });

  test('A/B 独立、旧 token 失效、选择可冷恢复', () async {
    final token = model.captureSettings()!;
    final selected = ChatResourceSelection(
      presetMode: ChatPresetMode.none,
      quickPhraseIds: ['phrase-a'],
    );
    model.setResources(token, selected);
    model.newSession();
    expect(
      model.currentSession!.resources,
      const ChatResourceSelection.empty(),
    );
    model.openSession(token.sessionId);
    expect(
      model.setResources(token, const ChatResourceSelection.empty()),
      isFalse,
    );
    expect(model.currentSession!.resources, selected);
    await model.flush();
    final cold = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      resources: resources,
    );
    await cold.ready;
    cold.openSession(token.sessionId);
    expect(cold.currentSession!.resources, selected);
    expect(transport.calls, isEmpty);
    cold.dispose();
    await cold.flush();
  });

  test('重试保留原资源；改版阻止请求且保留回合，新发使用当前设置', () async {
    model.setDraft('dock');
    model.send(model.draft);
    await _tick();
    model.stop();
    final old = model.turns.single;
    resources.catalog = _catalog(revision: 2);
    model.setResources(
      model.captureSettings()!,
      ChatResourceSelection(presetMode: ChatPresetMode.none),
    );
    model.retryLast();
    await _tick();
    expect(model.failure, ChatFailureKind.resourcesChanged);
    expect(transport.calls, hasLength(1));
    expect(model.turns.single, same(old));
    expect(model.draft, 'dock');
    model.sendWithCurrentResources();
    await _tick();
    expect(transport.calls, hasLength(2));
    expect(
      transport.calls.last.messages.first.content,
      isNot(contains('合成系统指令')),
    );
    // Freeze the existing transport default before the accepted turn is saved.
    expect(
      transport.calls.last.sampling,
      const SamplingParameters(maxTokens: 1024),
    );
    expect(model.turns.last.resourcePins, isEmpty);
    model.stop();
  });

  test('旧回合无资源时重试不补入今天的全局默认', () async {
    model.setResources(
      model.captureSettings()!,
      ChatResourceSelection(presetMode: ChatPresetMode.none),
    );
    model.send('old');
    await _tick();
    model.stop();
    model.setResources(
      model.captureSettings()!,
      const ChatResourceSelection.empty(),
    );
    resources.failLoad = true;
    model.retryLast();
    await _tick();
    expect(transport.calls, hasLength(2));
    expect(
      transport.calls.last.messages.first.content,
      isNot(contains('合成系统指令')),
    );
    model.stop();
  });

  test('重新生成从本轮之前重算世界书计时，保存失败恢复原检查点', () async {
    resources.catalog = ResourceCatalogSnapshot(
      revision: 1,
      worldbooks: [
        Worldbook(
          id: 'timed',
          name: '计时书',
          revision: 1,
          entries: [
            WorldbookEntry(
              id: 'tower',
              keys: ['塔'],
              content: '钟楼资料',
              cooldown: 3,
            ),
          ],
        ),
      ],
    );
    model.setResources(
      model.captureSettings()!,
      ChatResourceSelection(
        presetMode: ChatPresetMode.none,
        worldbookIds: ['timed'],
      ),
    );
    model.send('塔');
    await _tick();
    transport.calls.last
      ..text('原回复')
      ..finish();
    await _tick();
    final session = model.currentSession!;
    final before = session.worldbookTiming!.before;
    final count = session.worldbookMessageCountFor(session.turns.single);
    // A later checkpoint would suppress this entry. This turn must use before.
    session.worldbookTiming = WorldbookTimingCheckpoint(
      turnId: session.turns.single.id,
      before: before,
      after: WorldbookTimingState([
        WorldbookTimedEffect(
          bookId: 'timed',
          entryId: 'tower',
          revision: 1,
          activatedAt: count - 1,
          stickyUntil: count - 1,
          cooldownUntil: count + 2,
        ),
      ]),
    );
    final previous = session.worldbookTiming;
    storage.failSave = true;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(session.worldbookTiming, same(previous));
    expect(transport.calls, hasLength(1));

    storage.failSave = false;
    expect(model.regenerateLast(), isTrue);
    await _tick();
    expect(
      transport.calls.last.messages.map((message) => message.content).join(),
      contains('钟楼资料'),
    );
    expect(session.worldbookTiming!.before, same(before));
    expect(session.worldbookTiming!.after.effects.single.activatedAt, count);
    expect(session.worldbookTiming!.turnId, session.turns.single.id);
    model.stop();
  });

  test('缺失资源在接受前失败，不消耗游标、不落回合、不清草稿', () async {
    model.setResources(
      model.captureSettings()!,
      ChatResourceSelection(worldbookIds: ['removed']),
    );
    model.setDraft('draft');
    final cursors = model.currentSession!.routingCursors;
    model.send(model.draft);
    await _tick();
    expect(model.failure, ChatFailureKind.resourcesUnavailable);
    expect(model.turns, isEmpty);
    expect(model.draft, 'draft');
    expect(transport.calls, isEmpty);
    expect(model.currentSession!.routingCursors, same(cursors));
    await model.flush();
    expect(storage.records[model.sessionId]!.turns, isEmpty);
  });

  test('资源读取门禁期间停止不迟到发送；接受保存失败完整回滚', () async {
    final gate = Completer<ResourceCatalogSnapshot>();
    resources.loadBarrier = gate.future;
    model.setDraft('draft');
    model.send(model.draft);
    await _tick();
    expect(model.canChangeResources, isFalse);
    model.stop();
    gate.complete(_catalog());
    await _tick();
    expect(transport.calls, isEmpty);
    expect(model.turns, isEmpty);
    expect(model.draft, 'draft');
    resources.loadBarrier = null;
    storage.failSave = true;
    model.send(model.draft);
    await _tick();
    expect(transport.calls, isEmpty);
    expect(model.turns, isEmpty);
    expect(model.draft, 'draft');
    storage.failSave = false;
  });

  group('正则', () {
    void choose(List<RegexRule> rules) {
      resources.catalog = _withRules(rules);
      model.setResources(
        model.captureSettings()!,
        ChatResourceSelection(regexRuleIds: [for (final r in rules) r.id]),
      );
    }

    test('改写消息的规则在发送时改写用户消息、完成时改写回复，并照此保存', () async {
      choose([
        _kept('user', '/cat/g', 'cat cat', RegexPlacement.userInput),
        _kept('think', '/<think>.*?</think>/gs', '', RegexPlacement.aiOutput),
        // Shown only: neither kept nor sent.
        _kept(
          'shown',
          '/答/g',
          '显',
          RegexPlacement.aiOutput,
          scope: RegexScope.display,
        ),
      ]);
      model.setDraft('a cat');
      model.send(model.draft);
      await _tick();

      expect(model.turns.single.userText, 'a cat cat');
      expect(transport.calls.single.messages.last.content, 'a cat cat');
      expect(model.draft, isEmpty);

      transport.calls.single
        ..text('<think>想')
        ..text('</think>答')
        ..finish();
      await _tick();
      expect(model.turns.single.status, ChatTurnStatus.complete);
      expect(model.turns.single.assistantText, '答');
      await model.flush();
      final stored = storage.records[model.sessionId]!.turns.single;
      expect((stored.userText, stored.assistantText), ('a cat cat', '答'));
    });

    test('重试不再改写已保存的用户消息', () async {
      choose([_kept('user', '/cat/g', 'cat cat', RegexPlacement.userInput)]);
      model.setDraft('a cat');
      model.send(model.draft);
      await _tick();
      model.stop();
      await _tick();

      model.retryLast();
      await _tick();
      expect(transport.calls, hasLength(2));
      expect(transport.calls.last.messages.last.content, 'a cat cat');
      expect(model.turns.single.userText, 'a cat cat');
      model.stop();
    });

    test('重新生成使用新资源而不再次改写保存的用户消息', () async {
      choose([_kept('user', '/cat/g', 'cat cat', RegexPlacement.userInput)]);
      model.send('a cat');
      await _tick();
      transport.calls.last
        ..text('old reply')
        ..finish();
      await _tick();
      final original = model.turns.single.replies.single;
      choose([
        _kept('new-user', '/cat/g', 'wrong', RegexPlacement.userInput),
        _kept(
          'new-prompt',
          '/cat/g',
          'kitten',
          RegexPlacement.userInput,
          scope: RegexScope.prompt,
        ),
        _kept(
          'new-output',
          '/answer/g',
          'fresh reply',
          RegexPlacement.aiOutput,
        ),
      ]);
      model.setDraft('untouched');
      expect(model.regenerateLast(), isTrue);
      await _tick();
      expect(model.turns.single.userText, 'a cat cat');
      expect(transport.calls.last.messages.last.content, 'a kitten kitten');
      expect(model.turns.single.resourcePins!.map((pin) => pin.id), [
        'preset-a',
        'new-user',
        'new-prompt',
        'new-output',
      ]);
      transport.calls.last
        ..text('answer')
        ..finish();
      await _tick();
      expect(model.turns.single.assistantText, 'fresh reply');
      // 消息流投影重建回复对象；旧候选的正文、状态与资源快照按值保持。
      expect(model.turns.single.replies.first, equals(original));
      expect(model.draft, 'untouched');
    });

    test('把回复改成空白的规则不丢回复', () async {
      choose([_kept('wipe', '/.+/gs', '', RegexPlacement.aiOutput)]);
      model.setDraft('问');
      model.send(model.draft);
      await _tick();
      transport.calls.single
        ..text('答')
        ..finish();
      await _tick();

      expect(model.turns.single.status, ChatTurnStatus.complete);
      expect(model.turns.single.assistantText, '答');
    });

    test('无法运行的规则在发送前失败，不落回合、不清草稿', () async {
      choose([
        _kept(
          'broken',
          '/(/g',
          '',
          RegexPlacement.userInput,
          scope: RegexScope.prompt,
        ),
      ]);
      model.setDraft('draft');
      model.send(model.draft);
      await _tick();

      expect(model.failure, ChatFailureKind.resourceProcessing);
      expect(transport.calls, isEmpty);
      expect(model.turns, isEmpty);
      expect(model.draft, 'draft');
    });
  });
}
