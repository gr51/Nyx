// 验证世界书激活、确定性词元预算及旧字符预算兼容、递归、计时与位置排序。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';

/// Hands out the given rolls in turn, each a fraction of one.
final class _Dice implements Random {
  _Dice(this._rolls);

  final List<double> _rolls;
  int used = 0;

  @override
  double nextDouble() => _rolls[used++];

  @override
  bool nextBool() => throw UnimplementedError();

  @override
  int nextInt(int max) => throw UnimplementedError();
}

Worldbook _book(List<WorldbookEntry> entries, {String id = 'book'}) =>
    Worldbook(id: id, name: id, revision: 1, entries: entries);

WorldbookEntry _keyed(
  String id,
  List<String> keys, {
  String? content,
  int order = WorldbookEntry.defaultOrder,
}) => WorldbookEntry(id: id, keys: keys, content: content ?? id, order: order);

WorldbookEntry _constant(
  String id, {
  int order = WorldbookEntry.defaultOrder,
}) => WorldbookEntry(id: id, content: id, constant: true, order: order);

ActivatedLore _activate(
  List<WorldbookEntry> entries, {
  List<String> messages = const ['你好'],
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  String Function(String text)? expand,
  Random? random,
}) => activateWorldbooks(
  books: [_book(entries)],
  messages: messages,
  settings: settings,
  expand: expand,
  random: random ?? _Dice(const []),
);

/// The texts sent ahead of the character, which is where entries go unless
/// they say otherwise.
List<String> _sent(
  List<WorldbookEntry> entries, {
  List<String> messages = const ['你好'],
  WorldbookScanSettings settings = const WorldbookScanSettings(),
  String Function(String text)? expand,
  Random? random,
}) => _activate(
  entries,
  messages: messages,
  settings: settings,
  expand: expand,
  random: random,
).before;

void main() {
  group('触发', () {
    test('常驻词条不看关键词，停用或没有正文的词条不发送', () {
      expect(
        _sent([
          _constant('常驻'),
          _constant('停用').copyWith(enabled: false),
          _constant('空白').copyWith(content: '  \n'),
          _keyed('未命中', ['钟楼']),
          WorldbookEntry(id: 'none', content: '没有关键词'),
        ]),
        ['常驻'],
      );
      expect(
        activateWorldbooks(books: const [], messages: const ['你好']).isEmpty,
        isTrue,
      );
    });

    test('任意一个关键词出现即触发，默认不区分大小写、不要求整词', () {
      final entries = [
        _keyed('塔', ['钟楼', 'Tower']),
        _keyed('港', ['码头']),
      ];
      expect(_sent(entries, messages: ['去 tOWERs 看看']), ['塔']);
      expect(_sent(entries, messages: ['去码头']), ['港']);
      expect(_sent(entries, messages: ['哪里都不去']), isEmpty);
    });

    test('关键词按字面匹配，写成正则的关键词不生效', () {
      final entries = [
        _keyed('字面', ['a.c']),
        _keyed('正则', ['/a.c/i']),
        // Not a pattern that compiles, so ordinary text.
        _keyed('斜杠', ['/(/']),
      ];
      expect(_sent(entries, messages: ['abc']), isEmpty);
      expect(_sent(entries, messages: ['a.c']), ['字面']);
      expect(_sent(entries, messages: ['写 /(/ 吧']), ['斜杠']);
    });

    test('区分大小写与整词匹配可由词条覆盖默认设置', () {
      final plain = _keyed('词', ['Cat']);
      expect(_sent([plain], messages: ['a cat']), ['词']);
      expect(
        _sent([plain.copyWith(caseSensitive: () => true)], messages: ['a cat']),
        isEmpty,
      );
      expect(
        _sent(
          [plain],
          messages: ['a cat'],
          settings: const WorldbookScanSettings(caseSensitive: true),
        ),
        isEmpty,
      );
      expect(
        _sent(
          [plain.copyWith(caseSensitive: () => false)],
          messages: ['a cat'],
          settings: const WorldbookScanSettings(caseSensitive: true),
        ),
        ['词'],
      );

      final whole = plain.copyWith(matchWholeWords: () => true);
      expect(_sent([whole], messages: ['concatenate']), isEmpty);
      expect(_sent([whole], messages: ['cats']), isEmpty);
      expect(_sent([whole], messages: ['my_cat']), isEmpty);
      for (final text in ['cat', 'a cat.', '(cat)', '黑cat来了', 'scat cat']) {
        expect(_sent([whole], messages: [text]), ['词'], reason: text);
      }
      // A phrase of several words is looked for as written.
      expect(
        _sent(
          [
            _keyed('短语', ['black cat']).copyWith(matchWholeWords: () => true),
          ],
          messages: ['blackblack cats'],
        ),
        ['短语'],
      );
    });

    test('附加关键词按逻辑收窄已命中的词条', () {
      WorldbookEntry entry(WorldbookKeyLogic logic) => WorldbookEntry(
        id: logic.name,
        keys: const ['钟楼'],
        secondaryKeys: const ['夜', '雨'],
        logic: logic,
        content: logic.name,
      );
      final entries = WorldbookKeyLogic.values.map(entry).toList();
      List<String> names(String message) =>
          _sent(entries, messages: [message]).toList()..sort();

      expect(names('钟楼'), ['notAll', 'notAny']);
      expect(names('夜里的钟楼'), ['andAny', 'notAll']);
      expect(names('雨夜的钟楼'), ['andAll', 'andAny']);
      // Without the primary key nothing is checked at all.
      expect(names('雨夜'), isEmpty);
      // No secondary keys: the primary key decides alone.
      expect(
        _sent(
          [entry(WorldbookKeyLogic.andAll).copyWith(secondaryKeys: const [])],
          messages: ['钟楼'],
        ),
        ['andAll'],
      );
    });

    test('只扫描最近的几条消息，深度可由词条覆盖', () {
      final messages = ['很早提到钟楼', '中间', '最近', '现在'];
      final entry = _keyed('塔', ['钟楼']);
      expect(_sent([entry], messages: messages), isEmpty);
      expect(_sent([entry.copyWith(scanDepth: () => 4)], messages: messages), [
        '塔',
      ]);
      expect(
        _sent(
          [entry],
          messages: messages,
          settings: const WorldbookScanSettings(scanDepth: 10),
        ),
        ['塔'],
      );
      // Scanning nothing leaves only constant entries.
      expect(
        _sent([
          _keyed('现', ['现在']).copyWith(scanDepth: () => 0),
          _constant('常驻'),
        ], messages: messages),
        ['常驻'],
      );
      // A key does not match across two messages.
      expect(
        _sent([
          _keyed('跨', ['最近现在', '现在最近']),
        ], messages: messages),
        isEmpty,
      );
    });

    test('关键词与正文经过宏展开', () {
      String expand(String text) => text.replaceAll('{{char}}', '青禾');
      expect(
        _sent(
          [
            _keyed('名', ['{{char}}'], content: '{{char}}住在钟楼。'),
          ],
          messages: ['青禾: 你好'],
          expand: expand,
        ),
        ['青禾住在钟楼。'],
      );
      expect(
        _sent(
          [
            _keyed('名', ['{{char}}']),
          ],
          messages: ['青禾: 你好'],
        ),
        isEmpty,
      );
    });
  });

  group('递归', () {
    final chain = [
      _keyed('一', ['钟楼'], content: '钟楼旁有码头。'),
      _keyed('二', ['码头'], content: '码头停着渡船。'),
      _keyed('三', ['渡船'], content: '渡船去往对岸。'),
    ];

    test('已触发词条的正文继续触发其他词条', () {
      expect(_sent(chain, messages: ['去钟楼']), [
        '钟楼旁有码头。',
        '码头停着渡船。',
        '渡船去往对岸。',
      ]);
      expect(
        _sent(
          chain,
          messages: ['去钟楼'],
          settings: const WorldbookScanSettings(recursive: false),
        ),
        ['钟楼旁有码头。'],
      );
    });

    test('词条可以不触发别人、不被别人触发，或只被别人触发', () {
      expect(
        _sent(
          [chain[0].copyWith(preventRecursion: true), chain[1]],
          messages: ['去钟楼'],
        ),
        ['钟楼旁有码头。'],
      );
      expect(
        _sent(
          [chain[0], chain[1].copyWith(excludeRecursion: true), chain[2]],
          messages: ['去钟楼'],
        ),
        ['钟楼旁有码头。'],
      );
      final delayed = chain[1].copyWith(delayUntilRecursion: true);
      expect(_sent([delayed], messages: ['去码头']), isEmpty);
      expect(_sent([chain[0], delayed], messages: ['去钟楼']), [
        '钟楼旁有码头。',
        '码头停着渡船。',
      ]);
      // A constant entry that waits needs some other entry to start a round.
      final waiting = _constant('等待').copyWith(delayUntilRecursion: true);
      expect(_sent([waiting]), isEmpty);
      expect(_sent([waiting, _constant('常驻')]), ['等待', '常驻']);
    });

    test('不支持的外部策略明确跳过，数值延迟层级等待递归文本', () {
      final unsupported = _constant('不投递').copyWith(
        compatibility: const WorldbookEntryCompatibility.unsupported(
          position: WorldbookExternalPosition.outlet,
        ),
      );
      expect(unsupported.runtimeSupported, isFalse);
      expect(_sent([unsupported, _constant('常驻')]), ['常驻']);

      final start = _keyed('start', ['起点'], content: '中继');
      final firstTier = _keyed('tier-1', [
        '中继',
      ], content: '一级').copyWith(delayUntilRecursion: true);
      final secondTier = _keyed('tier-2', [
        '一级',
      ], content: '二级').copyWith(delayUntilRecursion: true);
      expect(_sent([start, firstTier, secondTier], messages: ['起点']), [
        '中继',
        '一级',
        '二级',
      ]);
      expect(_sent([secondTier], messages: ['一级']), isEmpty);
    });

    test('互相触发的词条各发送一次', () {
      expect(
        _sent(
          [
            _keyed('甲', ['乙', '起点'], content: '甲提到乙'),
            _keyed('乙', ['甲'], content: '乙提到甲'),
          ],
          messages: ['起点'],
        ),
        ['甲提到乙', '乙提到甲'],
      );
    });
  });

  group('互斥分组', () {
    WorldbookEntry member(
      String id, {
      String group = '天气',
      int weight = WorldbookEntry.defaultGroupWeight,
      bool override = false,
    }) => _constant(id)
        .copyWith(group: group, groupWeight: weight, groupOverride: override);

    test('同组同时触发时按权重抽取一条', () {
      final entries = [member('晴', weight: 300), member('雨'), member('雪')];
      // Weights 300 + 100 + 100: the roll picks by where it falls.
      expect(_sent(entries, random: _Dice([0.0])), ['晴']);
      expect(_sent(entries, random: _Dice([0.59])), ['晴']);
      expect(_sent(entries, random: _Dice([0.7])), ['雨']);
      expect(_sent(entries, random: _Dice([0.99])), ['雪']);
    });

    test('优先的词条直接胜出，不同分组互不影响', () {
      final dice = _Dice(const []);
      expect(
        _sent([
          member('晴'),
          member('雨', override: true),
          member('雪', override: true),
          member('独', group: '别的'),
          _constant('无组'),
        ], random: dice),
        ['雨', '独', '无组'],
      );
      expect(dice.used, 0);
    });

    test('分组里已有词条被发送后，后来触发的同组词条不再加入', () {
      expect(
        _sent([
          member('晴').copyWith(content: '晴天适合去钟楼'),
          WorldbookEntry(
            id: 'late',
            keys: const ['钟楼'],
            content: '后来的雨',
            group: '天气',
            delayUntilRecursion: true,
          ),
        ]),
        ['晴天适合去钟楼'],
      );
    });

    test('一个词条可以属于多个分组', () {
      final both = member('晴雨', group: '天气, 心情', override: true);
      expect(_sent([both, member('雨'), member('闷', group: '心情')]), ['晴雨']);
      expect(both.groups, ['天气', '心情']);
    });
  });

  group('概率与预算', () {
    test('带有自动化标识的词条不执行，也不进入运行时结果', () {
      final automated = _constant('自动化').copyWith(
        compatibility: WorldbookEntryCompatibility(automationId: 'workflow-id'),
      );
      expect(automated.runtimeSupported, isFalse);
      expect(_sent([automated]), isEmpty);
    });

    test('概率不足的词条本次不发送，也不会在递归中重掷', () {
      final half = _keyed('半', ['钟楼'], content: '钟楼').copyWith(probability: 50);
      expect(_sent([half], messages: ['钟楼'], random: _Dice([0.49])), ['钟楼']);
      expect(_sent([half], messages: ['钟楼'], random: _Dice([0.5])), isEmpty);

      final dice = _Dice([0.9]);
      expect(
        _sent(
          [half, _constant('常驻').copyWith(content: '又说钟楼')],
          messages: ['钟楼'],
          random: dice,
        ),
        ['又说钟楼'],
      );
      expect(dice.used, 1);

      final never = _constant('零').copyWith(probability: 0);
      expect(_sent([never], random: _Dice([0.0])), isEmpty);
      final always = _Dice(const []);
      expect(_sent([_constant('满')], random: always), ['满']);
      expect(always.used, 0);
    });

    test('显式旧字符预算超出后只加入不受限制的词条，并停止递归', () {
      const settings = WorldbookScanSettings(
        budget: 10,
        tokenEstimator: worldbookCharacterBudgetCost,
      );
      // Each text counts with the line break that joins it.
      expect(
        _sent([
          _constant('aaaa', order: 30),
          _constant('bbbb', order: 20),
          _constant('c', order: 10),
        ], settings: settings),
        ['bbbb', 'aaaa'],
      );
      expect(
        _sent([
          _constant('aaaa', order: 40),
          _constant('bbbbb', order: 30),
          _constant('c', order: 20),
          _constant('dddddddd', order: 10).copyWith(ignoreBudget: true),
        ], settings: settings),
        ['dddddddd', 'aaaa'],
      );
      expect(
        _sent([
          _constant('钟楼钟楼钟楼', order: 30),
          _constant('码头码头码头', order: 20),
          _keyed('late', ['钟楼'], content: '递归', order: 10),
        ], settings: settings),
        ['钟楼钟楼钟楼'],
      );
    });

    test('默认按词元估算而非 UTF-16 长度，并允许正好填满预算', () {
      expect(
        _sent([
          _constant('aaaa', order: 30),
          _constant('bbbb', order: 20),
          _constant('c', order: 10),
        ], settings: const WorldbookScanSettings(budget: 2)),
        ['bbbb', 'aaaa'],
      );
      expect(
        _sent([
          _constant('aaaa'),
          _constant('bbbb'),
          _constant('c'),
        ], settings: const WorldbookScanSettings(budget: 10)),
        ['aaaa', 'bbbb', 'c'],
      );
    });

    test('英文、中文、补充平面字符、标点和混合文本使用共同估算器', () {
      const cases = {
        'abcdefgh': 2,
        '钟楼': 2,
        '😀': 2,
        '𠀀': 1,
        'ééé': 2,
        'a,b!': 4,
        'abcd 钟😀!': 5,
        'abcd\r\n\t efgh': 2,
      };
      for (final MapEntry(key: text, value: tokens) in cases.entries) {
        final entry = _constant('entry').copyWith(content: text);
        expect(
          _sent([entry], settings: WorldbookScanSettings(budget: tokens)),
          [text],
          reason: text,
        );
        expect(
          _sent([entry], settings: WorldbookScanSettings(budget: tokens - 1)),
          isEmpty,
          reason: text,
        );
      }
    });

    test('先展开宏再按最终正文估算，不重复展开已接受词条', () {
      final context = MacroContext(charName: 'abcdefgh');
      var expansions = 0;
      String expand(String text) {
        expansions++;
        return expandMacros(text, context);
      }

      final entries = [_constant('entry').copyWith(content: '{{char}}')];
      expect(
        _sent(
          entries,
          settings: const WorldbookScanSettings(budget: 2),
          expand: expand,
        ),
        ['abcdefgh'],
      );
      expect(expansions, 1);
      expect(
        _sent(
          entries,
          settings: const WorldbookScanSettings(budget: 1),
          expand: expand,
        ),
        isEmpty,
      );
    });

    test('零预算仍允许 ignoreBudget，且忽略预算词条计入后续累计开销', () {
      final ignored = _constant(
        'abcdefgh',
        order: 30,
      ).copyWith(ignoreBudget: true);
      expect(
        _sent([
          _constant('normal', order: 40),
          ignored,
          _constant('later', order: 20),
        ], settings: const WorldbookScanSettings(budget: 0)),
        ['abcdefgh'],
      );
      expect(
        _sent([
          ignored,
          _constant('a', order: 20),
        ], settings: const WorldbookScanSettings(budget: 2)),
        ['abcdefgh'],
      );
    });

    test('词元溢出后不尝试较小的后续词条，也不继续递归或最低激活补扫', () {
      expect(
        _sent(
          [
            _constant('seed', order: 50),
            _constant('abcdefgh', order: 40),
            _constant('a', order: 30),
            _keyed('recursive', ['seed'], content: '递归', order: 20),
            _keyed('old', ['old'], content: '补扫', order: 10),
          ],
          messages: ['old', 'now'],
          settings: const WorldbookScanSettings(
            budget: 2,
            scanDepth: 1,
            minimumActivations: 5,
          ),
        ),
        ['seed'],
      );
    });

    test('递归轮次和多本世界书共享同一词元预算', () {
      final lore = activateWorldbooks(
        books: [
          _book([_constant('seed')], id: 'first'),
          _book([
            _keyed('next', ['seed'], content: 'abcd'),
            _keyed('overflow', ['abcd'], content: 'later'),
          ], id: 'second'),
        ],
        messages: const [],
        settings: const WorldbookScanSettings(budget: 2),
      );
      expect(lore.before, ['seed', 'abcd']);
    });

    test('同步和异步扫描均支持注入估算器，包含换行且每次只估算一次', () async {
      final books = [
        _book([
          _constant('first', order: 20).copyWith(sticky: () => 2),
          _constant('second', order: 10).copyWith(sticky: () => 2),
        ]),
      ];
      final measured = <String>[];
      final accepted = <String>[];
      final settings = WorldbookScanSettings(
        budget: 7,
        tokenEstimator: (text) {
          measured.add(text);
          return 7;
        },
      );
      final sync = evaluateWorldbooks(
        books: books,
        messages: const [],
        settings: settings,
        onActivated: (_, text) => accepted.add(text),
      );
      expect(measured, ['first\n', 'second\n']);
      expect(accepted, ['first']);
      expect(sync.lore.before, ['first']);
      expect(sync.timing.effects.map((effect) => effect.entryId), ['first']);
      measured.clear();
      accepted.clear();
      final async = await evaluateWorldbooksAsync(
        books: books,
        messages: const [],
        settings: settings,
        onActivated: (_, text) => accepted.add(text),
      );
      expect(measured, ['first\n', 'second\n']);
      expect(accepted, ['first']);
      expect(async.lore.before, sync.lore.before);
      expect(async.timing.effects.map((effect) => effect.entryId), ['first']);
    });

    test('默认词元估算在同步和异步路径一致', () async {
      final books = [
        _book([_constant('abcdefgh'), _constant('钟楼')]),
      ];
      const settings = WorldbookScanSettings(budget: 2);
      final sync = evaluateWorldbooks(
        books: books,
        messages: const [],
        settings: settings,
      );
      final async = await evaluateWorldbooksAsync(
        books: books,
        messages: const [],
        settings: settings,
      );
      expect(sync.lore.before, ['abcdefgh']);
      expect(async.lore.before, sync.lore.before);
    });

    test('估算器不能返回负开销绕过预算', () async {
      final settings = WorldbookScanSettings(tokenEstimator: (_) => -1);
      expect(
        () => _sent([_constant('a')], settings: settings),
        throwsArgumentError,
      );
      await expectLater(
        evaluateWorldbooksAsync(
          books: [
            _book([_constant('a')]),
          ],
          messages: const [],
          settings: settings,
        ),
        throwsArgumentError,
      );
    });

    test('会话默认和已保存字符预算保持 UTF-16 契约', () {
      const defaults = ChatWorldbookSettings.defaults();
      expect(defaults.effective.tokenEstimator('aaaa\n'), 5);
      expect(estimateTokens('aaaa\n'), 1);
      expect(
        _sent([
          _constant('aaaa'),
        ], settings: ChatWorldbookSettings(characterBudget: 4).effective),
        isEmpty,
      );
      expect(
        _sent([
          _constant('aaaa'),
        ], settings: ChatWorldbookSettings(characterBudget: 5).effective),
        ['aaaa'],
      );
      expect(defaults.effective.tokenEstimator('😀\n'), 3);
    });
  });

  group('位置', () {
    test('同一位置内次序大的靠后，次序相同按列出的顺序', () {
      expect(
        _sent([
          _constant('乙', order: 50),
          _constant('丁', order: 200),
          _constant('甲', order: 50),
          _constant('丙', order: 100),
        ]),
        ['乙', '甲', '丙', '丁'],
      );
    });

    test('多本世界书一起排序，同一本书只算一次', () {
      final first = _book([_constant('甲', order: 10)], id: 'first');
      final second = _book([_constant('乙', order: 5)], id: 'second');
      final lore = activateWorldbooks(
        books: [first, second, first],
        messages: const ['你好'],
        random: _Dice(const []),
      );
      expect(lore.before, ['乙', '甲']);
    });

    test('正文按词条的位置分开，同一深度与身份的合为一段', () {
      WorldbookEntry at(
        String id,
        WorldbookPosition position, {
        int depth = WorldbookEntry.defaultDepth,
        PromptRole role = PromptRole.system,
        int order = WorldbookEntry.defaultOrder,
      }) => _constant(
        id,
        order: order,
      ).copyWith(position: position, depth: depth, role: role);

      final lore = _activate([
        at('前', WorldbookPosition.beforeCharacter),
        at('后', WorldbookPosition.afterCharacter),
        at('例前', WorldbookPosition.examplesTop),
        at('例后', WorldbookPosition.examplesBottom),
        at('深二', WorldbookPosition.atDepth, order: 20),
        at('深一', WorldbookPosition.atDepth, order: 10),
        at('浅', WorldbookPosition.atDepth, depth: 0),
        at('用户', WorldbookPosition.atDepth, role: PromptRole.user),
      ]);

      expect(lore.before, ['前']);
      expect(lore.after, ['后']);
      expect(lore.examplesTop, ['例前']);
      expect(lore.examplesBottom, ['例后']);
      expect(
        {
          for (final block in lore.atDepth)
            (block.depth, block.role): block.text,
        },
        {
          (4, PromptRole.system): '深一\n深二',
          (0, PromptRole.system): '浅',
          (4, PromptRole.user): '用户',
        },
      );
      expect(lore.isEmpty, isFalse);
      expect(() => lore.before.add('x'), throwsUnsupportedError);
    });
  });
}
