// 验证定长匹配、原始世界书触发范围、出站消息隔离和回合重试的资源钉选。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/chat_resource_compiler.dart';
import 'package:nyx/features/chat_resources/domain/services/safe_chat_pattern.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

const _compiler = ChatResourceCompiler();

void main() {
  group('SafeChatPattern', () {
    test('定长匹配、绝对锚点和字面替换', () {
      final pattern = SafeChatPattern.compile(r'^[a-c]{2}\d\s.$');
      const replacement = r'$1\text';
      expect(pattern.replace('bc7\t文', replacement), replacement);
      for (final text in ['xbc7\t文', 'bc7\t文\n', 'bc7\t\n']) {
        expect(pattern.replace(text, replacement), text);
      }
      expect(SafeChatPattern.compile(r'a\.b').replace('a.b axb', '!'), '! axb');
      expect(SafeChatPattern.compile('aa').replace('aaa', 'aaaa'), 'aaaaa');
    });

    test('编译时拒绝语法子集以外的模式', () {
      for (final pattern in [
        '',
        r'^$',
        'a?',
        'a*',
        'a+',
        'a{1,2}',
        'a{2,}',
        'a{0}',
        'a{9}',
        '(a)',
        'a|b',
        r'\1',
        '(?=a)',
        r'\w',
        '[z-a]',
        '[a',
        '[]',
      ]) {
        expect(
          () => SafeChatPattern.compile(pattern),
          throwsFormatException,
          reason: 'pattern: $pattern',
        );
      }
    });

    test('分别限制源模式、展开宽度、输入、替换和输出', () {
      final literal = ''.padRight(64, 'a');
      final repeated = List.filled(8, 'a{8}').join();
      for (final pattern in [literal, repeated]) {
        expect(SafeChatPattern.compile(pattern).replace(literal, 'ok'), 'ok');
        expect(
          () => SafeChatPattern.compile('${pattern}a'),
          throwsFormatException,
        );
      }
      final pattern = SafeChatPattern.compile('x');
      final atLimit = ''.padRight(4096, 'x');
      expect(pattern.replace(atLimit, 'x'), atLimit);
      expect(pattern.replace('x', atLimit), atLimit);
      expect(() => pattern.replace('${atLimit}x', ''), throwsFormatException);
      expect(() => pattern.replace('', '${atLimit}x'), throwsFormatException);
      expect(() => pattern.replace('xx', atLimit), throwsFormatException);
    });
  });

  group('世界书', () {
    test('按会话书序用原文作不区分大小写的字面匹配，去重且最多三条', () {
      final first = _book('first', [
        _entry('system', '不应读取系统提示', keys: ['sys-token', 'preset-token']),
        _entry('regex', '不应读取正则输出', keys: ['rewritten']),
        _entry('metachar', '不应把键视为模式', keys: ['h.story']),
        _entry('disabled', '已关闭', constant: true, enabled: false),
        _entry('raw', 'lore-token', keys: ['raw.a+b', 'RAW.A+B']),
        _entry('recursive', '不应递归触发', keys: ['lore-token']),
        _entry('constant', '常驻', constant: true),
      ]);
      final second = _book('second', [
        _entry('duplicate', 'lore-token', constant: true),
        _entry('history', '历史命中', keys: ['history']),
        _entry('fourth', '超过条数', constant: true),
      ]);
      final catalog = ResourceCatalogSnapshot(
        presets: [_preset('style', 'preset-token')],
        defaultPresetId: 'style',
        worldbooks: [second, first],
        regexRules: [_rule('rewrite', r'RAW\.A\+B', 'rewritten')],
      );
      final messages = [
        _system('角色 sys-token'),
        _user('earlier'),
        _assistant('HiStOrY'),
        _user('before RAW.A+B after'),
      ];
      final before = _contents(messages);
      final result = _compiler.compileNewTurn(
        catalog: catalog,
        selection: ChatResourceSelection(
          worldbookIds: ['first', 'second'],
          regexRuleIds: ['rewrite'],
        ),
        messages: messages,
      );
      expect(_contents(result.messages), [
        '角色 sys-token\n\npreset-token\n\nlore-token\n\n常驻\n\n历史命中',
        'earlier',
        'HiStOrY',
        'before rewritten after',
      ]);
      expect(result.pins.map((p) => p.id), [
        'style',
        'first',
        'second',
        'rewrite',
      ]);
      expect(_contents(messages), before);
    });

    test('提供宏上下文时展开预设与命中条目的正文，匹配仍按原文', () {
      final catalog = ResourceCatalogSnapshot(
        presets: [_preset('style', '以{{char}}的口吻回应{{user}}。')],
        defaultPresetId: 'style',
        worldbooks: [
          _book('book', [
            _entry('named', '{{user}}认识{{char}}。', keys: ['{{char}}']),
            _entry('expanded', '不应按展开后的名字命中', keys: ['青禾']),
          ]),
        ],
      );
      final messages = [_system('角色'), _user('提到 {{char}}')];
      List<String> compile(MacroContext? macros) => _contents(
        _compiler
            .compile(
              catalog: catalog,
              selection: ChatResourceSelection(worldbookIds: ['book']),
              messages: messages,
              macros: macros,
            )
            .messages,
      );

      expect(compile(MacroContext(charName: '青禾', userName: '旅人')), [
        '角色\n\n以青禾的口吻回应旅人。\n\n旅人认识青禾。',
        '提到 {{char}}',
      ]);
      expect(compile(null), [
        '角色\n\n以{{char}}的口吻回应{{user}}。\n\n{{user}}认识{{char}}。',
        '提到 {{char}}',
      ]);
    });

    test('2048 个原始字符是当前提示与历史共享的扫描预算，不拼接消息', () {
      final book = _book('book', [
        _entry('now', '当前', keys: ['now']),
        _entry('late', '窗外', keys: ['outside']),
        _entry('past', '较早历史', keys: ['past']),
        _entry('split', '跨消息', keys: ['oknow', 'nowok']),
        _entry('ok', '最新后缀', keys: ['ok']),
      ]);
      final catalog = ResourceCatalogSnapshot(worldbooks: [book]);
      String systemFor(String prompt) => _compiler
          .compileNewTurn(
            catalog: catalog,
            selection: ChatResourceSelection(worldbookIds: ['book']),
            messages: [
              _system('角色'),
              _user('past'),
              _assistant('past-OK'),
              _user(prompt),
            ],
          )
          .messages
          .first
          .content;
      expect(systemFor('${'now'.padRight(2048, 'x')}outside'), '角色\n\n当前');
      // 只剩两个字符可读取最近助手消息，恰好是 OK。
      expect(systemFor('now'.padLeft(2046, 'x')), '角色\n\n当前\n\n最新后缀');
    });

    test('预设 8192 与世界书 1024 分别计数，世界书分隔符占预算', () {
      final prompt = ''.padRight(8192, 'p');
      final a = ''.padRight(510, 'a');
      final b = ''.padRight(510, 'b');
      final messages = [_system('角色'), _user('原文')];
      String compile(String preset, String last) => _compiler
          .compileNewTurn(
            catalog: ResourceCatalogSnapshot(
              presets: [_preset('p', preset)],
              defaultPresetId: 'p',
              worldbooks: [
                _book('b', [
                  _entry('one', a, constant: true),
                  _entry('two', last, constant: true),
                ]),
              ],
            ),
            selection: ChatResourceSelection(worldbookIds: ['b']),
            messages: messages,
          )
          .messages
          .first
          .content;
      expect(compile(prompt, b), '角色\n\n$prompt\n\n$a\n\n$b');
      expect(
        () => compile(prompt, '${b}b'),
        _throwsKind(ChatResourceCompileFailureKind.limit),
      );
      expect(
        () => compile('${prompt}p', b),
        _throwsKind(ChatResourceCompileFailureKind.limit),
      );
      expect(_contents(messages), ['角色', '原文']);
    });
  });

  group('出站消息副本', () {
    test('只变换当前和近三组已完成 user，按会话顺序执行；快捷短语不参与编译', () {
      final catalog = ResourceCatalogSnapshot(
        worldbooks: [
          _book('nohit', [
            _entry('outside', '不应命中', keys: ['old-only', 'pending-only']),
          ]),
        ],
        // 目录展示顺序与会话选择顺序相反。
        regexRules: [
          _rule('second', 'stage', 'done', order: 1, revision: 3),
          _rule('first', 'raw', 'stage', order: 9, revision: 8),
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
      final messages = [
        _system('raw'),
        _user('raw old-only'),
        _assistant('raw old-only'),
        for (var i = 1; i <= 3; i++) ...[_user('raw $i'), _assistant('raw $i')],
        _user('raw pending-only'),
        _user('raw now'),
      ];
      final before = _contents(messages);
      final result = _compiler.compileNewTurn(
        catalog: catalog,
        selection: ChatResourceSelection(
          worldbookIds: ['nohit'],
          regexRuleIds: ['first', 'second', 'off'],
          quickPhraseIds: ['phrase', 'deletedPlugin'], // 草稿引用缺失也不阻塞发送。
        ),
        messages: messages,
      );
      expect(_contents(result.messages), [
        'raw',
        'raw old-only',
        'raw old-only',
        for (var i = 1; i <= 3; i++) ...['done $i', 'raw $i'],
        'raw pending-only',
        'done now',
      ]);
      expect(result.messages.map((m) => m.role), messages.map((m) => m.role));
      expect(result.pins, [
        _pin(ResourceKind.worldbook, 'nohit', 1),
        _pin(ResourceKind.regex, 'first', 8),
        _pin(ResourceKind.regex, 'second', 3),
        _pin(ResourceKind.regex, 'off', 13),
      ]);
      expect(result.messages.clear, throwsUnsupportedError);
      expect(result.pins.clear, throwsUnsupportedError);
      expect(_contents(messages), before);
    });

    test('不支持的规则或中途替换超限均整体失败，不写回原始消息', () {
      final messages = [
        _system('角色'),
        _user(''.padRight(2049, 'x')),
        _assistant('x'),
        _user('x'),
      ];
      final before = _contents(messages);
      ChatResourceCompileResult compile(RegexRule second) =>
          _compiler.compileNewTurn(
            catalog: ResourceCatalogSnapshot(
              regexRules: [_rule('one', 'x', 'y'), second],
            ),
            selection: ChatResourceSelection(regexRuleIds: ['one', 'two']),
            messages: messages,
          );
      expect(
        () => compile(_rule('two', 'y?', 'z')),
        _throwsKind(ChatResourceCompileFailureKind.invalid),
      );
      expect(_contents(messages), before);
      expect(
        () => compile(_rule('two', 'y', 'yy')),
        _throwsKind(ChatResourceCompileFailureKind.limit),
      );
      expect(_contents(messages), before);
    });
  });

  group('重试', () {
    test('忽略当前选择、默认预设和目录顺序，空 pins 表示无资源', () {
      final original = _preset('original', '初始预设', revision: 7);
      final other = _preset('other', '其他预设', revision: 14);
      final one = _rule('one', 'x', 'y', revision: 9);
      final two = _rule('two', 'y', 'z', revision: 12);
      final messages = [_system('角色'), _user('x')];
      final initial = _compiler.compileNewTurn(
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
            catalog: latest,
            selection: ChatResourceSelection(regexRuleIds: ['absent']),
            messages: messages,
            retryPins: pins,
          );
      final same = retry(initial.pins);
      expect(same.pins, initial.pins);
      expect(_contents(same.messages), ['角色\n\n初始预设', 'z']);
      final reversed = retry([initial.pins[2], initial.pins[1]]);
      expect(_contents(reversed.messages), ['角色', 'y']);
      final empty = retry([]);
      expect(empty.pins, isEmpty);
      expect(_contents(empty.messages), _contents(messages));
    });

    test('固定资源被删除或修订不一致分别返回 missing 和 changed', () {
      final messages = [_system('角色'), _user('原文')];
      final pins = [_pin(ResourceKind.preset, 'p', 7)];
      ChatResourceCompileResult retry(List<Preset> presets) =>
          _compiler.compileRetry(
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
      expect(_contents(messages), ['角色', '原文']);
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
    Preset(id: id, name: id, revision: revision, systemPrompt: text);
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
  int order = 0,
  int revision = 1,
  bool enabled = true,
}) => RegexRule(
  id: id,
  name: id,
  revision: revision,
  pattern: pattern,
  replacement: replacement,
  order: order,
  enabled: enabled,
);
ChatResourcePin _pin(ResourceKind kind, String id, int revision) =>
    ChatResourcePin(kind: kind, id: id, revision: revision);
ChatMessage _system(String text) =>
    ChatMessage(role: ChatMessageRole.system, content: text);
ChatMessage _user(String text) =>
    ChatMessage(role: ChatMessageRole.user, content: text);
ChatMessage _assistant(String text) =>
    ChatMessage(role: ChatMessageRole.assistant, content: text);
List<String> _contents(List<ChatMessage> messages) =>
    messages.map((m) => m.content).toList();
