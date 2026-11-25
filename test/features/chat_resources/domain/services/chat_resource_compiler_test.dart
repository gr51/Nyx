// 验证世界书只扫描原始对话、正则规则按会话顺序交出，以及回合重试的资源钉选。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/services/chat_resource_compiler.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

import '../../../../support/preset_fixtures.dart';

const _compiler = ChatResourceCompiler();

void main() {
  group('世界书', () {
    test('只扫描原始对话，不读预设正文，按会话书序固定修订', () {
      final first = _book('first', [
        _entry('preset', '不应读取预设正文', keys: ['preset-token']),
        _entry('disabled', '已关闭', constant: true, enabled: false),
        _entry('raw', 'lore-token', keys: ['RAW.A+B']),
        _entry('constant', '常驻', constant: true),
      ]);
      final second = _book('second', [
        _entry('history', '历史命中', keys: ['history']),
      ]);
      final catalog = ResourceCatalogSnapshot(
        presets: [_preset('style', 'preset-token')],
        defaultPresetId: 'style',
        worldbooks: [second, first],
        regexRules: [_rule('rewrite', r'/RAW\.A\+B/g', 'rewritten')],
      );
      final messages = [
        _user('earlier'),
        _assistant('HiStOrY'),
        _user('before RAW.A+B after'),
      ];
      final before = _contents(messages);
      final result = _compiler.newTurn(
        catalog: catalog,
        selection: ChatResourceSelection(
          worldbookIds: ['first', 'second'],
          regexRuleIds: ['rewrite'],
        ),
        messages: messages,
      );
      expect(result.lore.before, ['lore-token', '常驻', '历史命中']);
      expect(result.rules.map((rule) => rule.id), ['rewrite']);
      expect(result.preset, same(catalog.presets.single));
      expect(result.pins.map((p) => p.id), [
        'style',
        'first',
        'second',
        'rewrite',
      ]);
      expect(_contents(messages), before);
    });

    test('没有选用世界书时不产生正文', () {
      final result = _compiler.newTurn(
        catalog: ResourceCatalogSnapshot(
          worldbooks: [
            _book('book', [_entry('constant', '常驻', constant: true)]),
          ],
        ),
        selection: const ChatResourceSelection.empty(),
        messages: [_user('原文')],
      );
      expect(result.lore.isEmpty, isTrue);
      expect(result.pins, isEmpty);
    });

    test('角色自带的世界书排在选用的之前，目录里没有时略过，重复选用只发一次', () {
      final own = _book('lore-card', [_entry('own', '自带', constant: true)]);
      final other = _book('other', [_entry('other', '另选', constant: true)]);
      ChatResourceCompileResult compile(
        List<Worldbook> books,
        ChatResourceSelection selection,
      ) => _compiler.newTurn(
        catalog: ResourceCatalogSnapshot(worldbooks: books),
        selection: selection,
        messages: [_user('原文')],
      );

      final both = compile(
        [other, own],
        ChatResourceSelection(
          characterWorldbookId: 'lore-card',
          worldbookIds: ['other'],
        ),
      );
      expect(both.pins.map((pin) => pin.id), ['lore-card', 'other']);
      expect(both.lore.before, ['自带', '另选']);

      // A card without a saved worldbook, or one deleted since, is no error.
      final absent = compile([
        other,
      ], ChatResourceSelection(characterWorldbookId: 'lore-card'));
      expect(absent.pins, isEmpty);
      expect(absent.lore.isEmpty, isTrue);

      final twice = compile(
        [other, own],
        ChatResourceSelection(
          characterWorldbookId: 'lore-card',
          worldbookIds: ['other', 'lore-card'],
        ),
      );
      expect(twice.pins.map((pin) => pin.id), ['other', 'lore-card']);
      expect(twice.lore.before, ['另选', '自带']);
    });

    test('自带的世界书不占选用的 32 本名额，重试时一并固定', () {
      final books = [
        _book('lore-card', [_entry('own', '自带', constant: true)]),
        for (var index = 0; index < 32; index++)
          _book('book-$index', [_entry('entry-$index', '第 $index 本')]),
      ];
      final catalog = ResourceCatalogSnapshot(worldbooks: books);
      final first = _compiler.newTurn(
        catalog: catalog,
        selection: ChatResourceSelection(
          characterWorldbookId: 'lore-card',
          worldbookIds: [
            for (var index = 0; index < 32; index++) 'book-$index',
          ],
        ),
        messages: [_user('原文')],
      );
      expect(first.pins, hasLength(33));
      expect(
        first.pins.length,
        lessThanOrEqualTo(ChatResourceCompiler.maxPins),
      );

      final retried = _compiler.retry(
        catalog: catalog,
        messages: [_user('原文')],
        pins: first.pins,
      );
      expect(retried.pins, first.pins);
      expect(retried.lore.before, ['自带']);
      expect(
        () => _compiler.retry(
          catalog: ResourceCatalogSnapshot(
            worldbooks: [...books, _book('extra', const [])],
          ),
          messages: [_user('原文')],
          pins: [...first.pins, _pin(ResourceKind.worldbook, 'extra', 1)],
        ),
        _throwsKind(ChatResourceCompileFailureKind.limit),
      );
    });

    test('提供宏上下文时展开关键词与正文，并可按说话人的名字命中', () {
      final catalog = ResourceCatalogSnapshot(
        worldbooks: [
          _book('book', [
            _entry('named', '{{user}}认识{{char}}。', keys: ['{{char}}']),
            _entry('speaker', '旅人在说话。', keys: ['旅人:']),
          ]),
        ],
      );
      ChatResourceCompileResult compile(String prompt, MacroContext? macros) =>
          _compiler.compile(
            resources: _compiler.resolve(
              catalog: catalog,
              selection: ChatResourceSelection(worldbookIds: ['book']),
            ),
            messages: [_user(prompt)],
            macros: macros,
            random: Random(1),
          );
      final macros = MacroContext(charName: '青禾', userName: '旅人');

      final named = compile('提到青禾', macros);
      expect(named.lore.before, ['旅人认识青禾。', '旅人在说话。']);
      expect(compile('你好', macros).lore.before, ['旅人在说话。']);
      // Without macros keys are literal and no speaker is named.
      expect(compile('提到青禾', null).lore.isEmpty, isTrue);
      expect(compile('写下 {{char}}', null).lore.before, ['{{user}}认识{{char}}。']);
    });
  });

  group('预设', () {
    final catalog = ResourceCatalogSnapshot(
      presets: [_preset('global', '全局'), _preset('own', '会话')],
      defaultPresetId: 'global',
    );
    Preset? compile(ChatResourceSelection selection) => _compiler
        .newTurn(
          catalog: catalog,
          selection: selection,
          messages: [_user('原文')],
        )
        .preset;

    test('会话沿用全局默认、另选一个或不用预设', () {
      expect(compile(const ChatResourceSelection.empty())?.id, 'global');
      expect(
        compile(
          ChatResourceSelection(
            presetMode: ChatPresetMode.selected,
            presetId: 'own',
          ),
        )?.id,
        'own',
      );
      expect(
        compile(ChatResourceSelection(presetMode: ChatPresetMode.none)),
        isNull,
      );
    });

    test('对话必须以当前用户消息结尾', () {
      for (final messages in [
        <ChatMessage>[],
        [_user('原文'), _assistant('回复')],
      ]) {
        expect(
          () => _compiler.newTurn(
            catalog: catalog,
            selection: const ChatResourceSelection.empty(),
            messages: messages,
          ),
          _throwsKind(ChatResourceCompileFailureKind.invalid),
        );
      }
    });
  });

  group('正则规则', () {
    test('按会话顺序交出启用的规则，停用的只固定修订；快捷短语不参与编译', () {
      final catalog = ResourceCatalogSnapshot(
        // 目录顺序与会话选择顺序相反。
        regexRules: [
          _rule('second', 'stage', 'done', revision: 3),
          _rule('first', 'raw', 'stage', revision: 8),
          _rule('off', 'done', 'disabled', enabled: false, revision: 13),
        ],
        quickPhrases: const [
          QuickPhrase(
            id: 'phrase',
            name: '草稿',
            actionName: '插入',
            text: '仅草稿使用',
          ),
        ],
      );
      final messages = [_user('raw now')];
      final result = _compiler.newTurn(
        catalog: catalog,
        selection: ChatResourceSelection(
          regexRuleIds: ['first', 'second', 'off'],
          quickPhraseIds: ['phrase', 'deletedPlugin'], // 草稿引用缺失也不阻塞发送。
        ),
        messages: messages,
      );
      expect(result.rules.map((rule) => rule.id), ['first', 'second']);
      expect(result.pins, [
        _pin(ResourceKind.regex, 'first', 8),
        _pin(ResourceKind.regex, 'second', 3),
        _pin(ResourceKind.regex, 'off', 13),
      ]);
      expect(result.rules.clear, throwsUnsupportedError);
      expect(result.pins.clear, throwsUnsupportedError);
      // 编译只挑出规则，改写由调用方在后台匹配。
      expect(_contents(messages), ['raw now']);
    });
  });

  group('重试', () {
    test('忽略当前选择、默认预设和目录顺序，空 pins 表示无资源', () {
      final original = _preset('original', '初始预设', revision: 7);
      final other = _preset('other', '其他预设', revision: 14);
      final one = _rule('one', 'x', 'y', revision: 9);
      final two = _rule('two', 'y', 'z', revision: 12);
      final messages = [_user('x')];
      final initial = _compiler.newTurn(
        catalog: ResourceCatalogSnapshot(
          revision: 12,
          presets: [original],
          defaultPresetId: 'original',
          regexRules: [one, two],
        ),
        selection: ChatResourceSelection(regexRuleIds: ['one', 'two']),
        messages: messages,
      );
      expect(initial.pins, [
        _pin(ResourceKind.preset, 'original', 7),
        _pin(ResourceKind.regex, 'one', 9),
        _pin(ResourceKind.regex, 'two', 12),
      ]);
      final latest = ResourceCatalogSnapshot(
        revision: 14,
        presets: [other, original],
        defaultPresetId: 'other',
        regexRules: [two, one],
      );
      ChatResourceCompileResult retry(List<ChatResourcePin> pins) =>
          _compiler.compile(
            resources: _compiler.resolve(
              catalog: latest,
              selection: ChatResourceSelection(regexRuleIds: ['absent']),
              retryPins: pins,
            ),
            messages: messages,
          );
      final same = retry(initial.pins);
      expect(same.pins, initial.pins);
      expect(same.preset?.id, 'original');
      expect(same.rules.map((rule) => rule.id), ['one', 'two']);
      final reversed = retry([initial.pins[2], initial.pins[1]]);
      expect(reversed.preset, isNull);
      expect(reversed.rules.map((rule) => rule.id), ['two', 'one']);
      final empty = retry([]);
      expect(empty.pins, isEmpty);
      expect(empty.preset, isNull);
      expect(empty.rules, isEmpty);
    });

    test('固定资源被删除或修订不一致分别返回 missing 和 changed', () {
      final messages = [_user('原文')];
      final pins = [_pin(ResourceKind.preset, 'p', 7)];
      ChatResourceCompileResult retry(List<Preset> presets) => _compiler.retry(
        catalog: ResourceCatalogSnapshot(presets: presets),
        messages: messages,
        pins: pins,
      );
      expect(
        () => retry([]),
        _throwsKind(ChatResourceCompileFailureKind.missing),
      );
      expect(
        () => retry([_preset('p', '已修改', revision: 8)]),
        _throwsKind(ChatResourceCompileFailureKind.changed),
      );
      expect(_contents(messages), ['原文']);
    });
  });
}

Matcher _throwsKind(ChatResourceCompileFailureKind kind) => throwsA(
  isA<ChatResourceCompileException>().having(
    (error) => error.kind,
    'kind',
    kind,
  ),
);

Preset _preset(String id, String text, {int revision = 1}) =>
    presetWithMain(id, text, revision: revision);
Worldbook _book(String id, List<WorldbookEntry> entries) =>
    Worldbook(id: id, name: id, revision: 1, entries: entries);
WorldbookEntry _entry(
  String id,
  String text, {
  List<String> keys = const [],
  bool constant = false,
  bool enabled = true,
}) => WorldbookEntry(
  id: id,
  keys: keys,
  content: text,
  constant: constant,
  enabled: enabled,
);
RegexRule _rule(
  String id,
  String pattern,
  String replacement, {
  int revision = 1,
  bool enabled = true,
}) => RegexRule(
  id: id,
  name: id,
  revision: revision,
  pattern: pattern,
  replacement: replacement,
  enabled: enabled,
);
ChatResourcePin _pin(ResourceKind kind, String id, int revision) =>
    ChatResourcePin(kind: kind, id: id, revision: revision);
ChatMessage _user(String text) =>
    ChatMessage(role: ChatMessageRole.user, content: text);
ChatMessage _assistant(String text) =>
    ChatMessage(role: ChatMessageRole.assistant, content: text);
List<String> _contents(List<ChatMessage> messages) =>
    messages.map((m) => m.content).toList();

extension on ChatResourceCompiler {
  ChatResourceCompileResult newTurn({
    required ResourceCatalogSnapshot catalog,
    required ChatResourceSelection selection,
    required List<ChatMessage> messages,
  }) => compile(
    resources: resolve(catalog: catalog, selection: selection),
    messages: messages,
  );

  /// The current selection and global default are never consulted on retry.
  ChatResourceCompileResult retry({
    required ResourceCatalogSnapshot catalog,
    required List<ChatMessage> messages,
    required List<ChatResourcePin> pins,
  }) => compile(
    resources: resolve(
      catalog: catalog,
      selection: const ChatResourceSelection.empty(),
      retryPins: pins,
    ),
    messages: messages,
  );
}
