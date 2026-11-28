// 验证宏展开的角色、请求上下文、词元上限、变量与安全条件分支，以及未知宏和恶意输入边界。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';

final class _RecordingVariables implements MacroVariableResolver {
  final calls = <(String, List<String>)>[];

  @override
  String? resolve(String name, List<String> arguments) {
    calls.add((name, arguments));
    return name == 'getvar' && arguments.single == 'name' ? '旅人' : null;
  }
}

/// Returns scripted values, reduced into the requested range.
final class _ScriptedRandom implements Random {
  _ScriptedRandom(this.values);

  final List<int> values;
  var _next = 0;

  @override
  int nextInt(int max) => values[_next++ % values.length] % max;

  @override
  double nextDouble() => 0;

  @override
  bool nextBool() => false;
}

MacroContext _context({
  Map<String, String> values = const {},
  DateTime? now,
  List<int> rolls = const [0],
  String seed = 'chat-1',
  bool scripted = true,
  bool repeatable = false,
}) => MacroContext(
  charName: '青禾',
  userName: '旅人',
  values: values,
  now: () => now ?? DateTime(2026, 3, 9, 7, 5),
  random: scripted ? _ScriptedRandom(rolls) : null,
  stableSeed: seed,
  repeatable: repeatable,
);

String _expand(String text, [MacroContext? context]) =>
    expandMacros(text, context ?? _context());

void main() {
  group('names', () {
    test('expands char and user in any letter case, with inner spaces', () {
      expect(_expand('{{char}}对{{user}}说'), '青禾对旅人说');
      expect(_expand('{{CHAR}} {{User}} {{ char }}'), '青禾 旅人 青禾');
    });

    test('falls back to a neutral user name', () {
      expect(expandMacros('{{user}}', MacroContext(charName: 'A')), 'User');
    });

    test('accepts the angle-bracket spellings of older cards', () {
      expect(_expand('<USER>、<user>、<BOT>、<Char>'), '旅人、旅人、青禾、青禾');
      expect(_expand('<START> <b>'), '<START> <b>');
    });
  });

  group('text that is not a macro', () {
    test('is returned untouched', () {
      for (final text in [
        '',
        '没有宏。',
        '{"a":{"b":1}}',
        '{{char}',
        '{char}}',
        '{{',
        '}}',
        '{{}}',
        '{{ }}',
        '{{123}}',
      ]) {
        expect(_expand(text), text, reason: text);
      }
    });

    test('keeps unknown macros while expanding known ones inside them', () {
      expect(_expand('{{getvar::hp}}'), '{{getvar::hp}}');
      expect(_expand('{{setvar::name::{{char}}}}'), '{{setvar::name::青禾}}');
      expect(_expand('{{未知}}{{char}}'), '{{未知}}青禾');
    });

    test('keeps a simple name that is given arguments', () {
      expect(_expand('{{user::x}}'), '{{user::x}}');
      expect(_expand('{{char 1}}'), '{{char 1}}');
      expect(_expand('{{char.name}}'), '{{char.name}}');
    });

    test('treats surplus braces as ordinary text', () {
      expect(_expand('{{{char}}}'), '{青禾}');
      expect(_expand('{{char}} 与 {{'), '青禾 与 {{');
      expect(_expand('{{ {{char}}'), '{{ 青禾');
    });

    test('unescapes braces written with backslashes', () {
      expect(_expand(r'\{\{char\}\} 是 {{char}}'), '{{char}} 是 青禾');
      expect(_expand(r'只有 \{\{user\}\}'), '只有 {{user}}');
    });
  });

  group('values', () {
    final context = _context(
      values: {
        MacroValue.description: ' {{char}}住在山里。 ',
        MacroValue.persona: '{{user}}是来访者。',
        MacroValue.original: '默认指令',
      },
    );

    test('expands a value together with the macros it contains', () {
      expect(_expand('[{{description}}]', context), '[青禾住在山里。]');
      expect(_expand('{{persona}}', context), '旅人是来访者。');
      expect(_expand('{{ORIGINAL}}。', context), '默认指令。');
    });

    test('accepts every alias of a value', () {
      expect(_expand('{{charDescription}}', context), '青禾住在山里。');
      final all = _context(
        values: {for (final name in MacroValue.aliases.values) name: name},
      );
      for (final MapEntry(key: alias, value: name)
          in MacroValue.aliases.entries) {
        expect(_expand('{{$alias}}', all), name, reason: alias);
      }
    });

    test('expands a known value that is not set to nothing', () {
      expect(_expand('[{{scenario}}{{greeting}}]', context), '[]');
    });

    test('accepts older spellings inside a value', () {
      final legacy = _context(values: {MacroValue.scenario: '<USER>遇见<BOT>'});
      expect(_expand('{{scenario}}', legacy), '旅人遇见青禾');
    });

    test('stops a value that refers back to itself', () {
      final loop = _context(
        values: {
          MacroValue.description: '甲{{personality}}',
          MacroValue.personality: '乙{{description}}',
        },
      );
      expect(_expand('{{description}}', loop), '甲乙');
      expect(_expand('{{personality}}', loop), '乙甲');
    });

    test('withValues adds to a context without changing it', () {
      final extended = context.withValues({MacroValue.original: '另一条'});
      expect(_expand('{{original}}', extended), '另一条');
      expect(_expand('{{original}}', context), '默认指令');
      expect(_expand('{{user}}{{description}}', extended), '旅人青禾住在山里。');
      expect(
        () => context.values[MacroValue.original] = 'x',
        throwsUnsupportedError,
      );
    });
  });

  group('request context', () {
    test('known request macros without context resolve to empty', () {
      expect(
        _expand('[{{model}}|{{input}}|{{maxPrompt}}|{{maxResponse}}]'),
        '[|||]',
      );
      expect(_expand('{{maxPromptTokens}}{{maxResponseTokens}}'), '');
    });

    test('model identifier or display text is supplied by the caller', () {
      for (final model in ['provider/model-v2', '模型显示名', '']) {
        final context = _context(values: {MacroValue.model: model});
        expect(_expand('{{model}}|{{ MODEL }}', context), '$model|$model');
      }
    });

    test('input prefers an explicit draft, including empty or whitespace', () {
      final context = _context(values: {MacroValue.lastUserMessage: '上一条'});
      expect(_expand('{{input}}', context), '上一条');
      for (final draft in ['当前输入', '', ' \n  ']) {
        final withDraft = context.withValues({MacroValue.input: draft});
        expect(_expand('[{{ INPUT }}]', withDraft), '[$draft]');
        expect(_expand('{{lastUserMessage}}', withDraft), '上一条');
      }
      expect(_expand('{{input}}', context), '上一条');
    });

    test('input does not substitute the latest assistant message', () {
      expect(
        _expand(
          '{{input}}',
          _context(
            values: {
              MacroValue.lastMessage: '最新回复',
              MacroValue.lastCharMessage: '最新回复',
            },
          ),
        ),
        '',
      );
    });

    test('token limits support case-insensitive macros and ST aliases', () {
      final context = _context(
        values: {MacroValue.maxPrompt: '8192', MacroValue.maxResponse: '2048'},
      );
      expect(
        _expand(
          '{{maxPrompt}}|{{MAXPROMPT}}|{{ maxPromptTokens }}|'
          '{{maxResponse}}|{{MAXRESPONSE}}|{{maxResponseTokens}}',
          context,
        ),
        '8192|8192|8192|2048|2048|2048',
      );
      expect(
        _expand(
          '{{maxPrompt}}/{{maxResponse}}',
          _context(values: {'maxPrompt': ' 4096 ', 'maxResponse': '0'}),
        ),
        '4096/0',
      );
    });

    test('invalid limits are empty and never interpreted as code', () {
      for (final field in [MacroValue.maxPrompt, MacroValue.maxResponse]) {
        for (final invalid in [
          '',
          ' ',
          '-1',
          '+1',
          '1.5',
          '1e6',
          'NaN',
          'Infinity',
          '0x100',
          '01',
          '１２',
          '10000000000000000',
          '{{roll::6}}',
          '<%= 42 %>',
          '42; run()',
        ]) {
          expect(
            _expand('{{$field}}', _context(values: {field: invalid})),
            '',
            reason: '$field=$invalid',
          );
        }
        for (final valid in ['0', '1', '9999999999999999']) {
          expect(
            _expand('{{$field}}', _context(values: {field: valid})),
            valid,
          );
        }
      }
    });

    test(
      'canonical limits take precedence and an absent limit is not inferred',
      () {
        expect(
          _expand(
            '{{maxPrompt}}/{{maxResponse}}',
            _context(
              values: {
                MacroValue.maxPrompt: '',
                'maxPrompt': '99',
                MacroValue.maxResponse: '16',
                'maxResponse': '32',
              },
            ),
          ),
          '/16',
        );
        expect(
          _expand(
            '{{maxPrompt}}/{{maxResponse}}',
            _context(
              values: {'contextTokens': '8192', MacroValue.maxResponse: '100'},
            ),
          ),
          '/100',
        );
      },
    );

    test(
      'request macros reject arguments instead of silently consuming them',
      () {
        for (final name in [
          'model',
          'input',
          'maxPrompt',
          'maxResponse',
          'maxPromptTokens',
          'maxResponseTokens',
        ]) {
          for (final suffix in ['::x', ':x', ' x', '.value']) {
            final source = '{{$name$suffix}}';
            expect(_expand(source), source);
          }
        }
      },
    );

    test('model and input remain literal and never invoke nested macros', () {
      const payload = ' {{char}}{{setvar::key::value}}{{roll::6}}<%= 42 %> ';
      final resolver = _RecordingVariables();
      for (final field in [
        MacroValue.model,
        MacroValue.input,
        MacroValue.lastUserMessage,
      ]) {
        final macro = field == MacroValue.lastUserMessage ? 'input' : field;
        expect(
          expandMacros(
            '{{$macro}}',
            _context(values: {field: payload}),
            variables: resolver,
            templateVariables: const {},
          ),
          payload,
        );
      }
      expect(resolver.calls, isEmpty);
    });

    test('request values compose with nesting and are rewritten once', () {
      final context = _context(
        values: {
          MacroValue.input: '草稿',
          MacroValue.model: 'model-id',
          MacroValue.maxPrompt: '8000',
          MacroValue.description: '{{model}}: {{input}} ({{maxPrompt}})',
        },
      );
      final rewritten = <String>[];
      expect(
        expandMacros(
          '{{description}}',
          context,
          onValue: (value) {
            rewritten.add(value);
            return '[$value]';
          },
        ),
        '[model-id: 草稿 (8000)]',
      );
      expect(rewritten, ['model-id: 草稿 (8000)']);
      expect(_expand('{{random::{{input}}::unused}}', context), '草稿');
    });

    test(
      'request values are deterministic and bounded by the output limit',
      () {
        final context = MacroContext(
          charName: 'A',
          values: {
            MacroValue.model: 'model',
            MacroValue.input: 'text',
            MacroValue.maxPrompt: '100',
            MacroValue.maxResponse: '20',
          },
          now: () => throw StateError('must not read the clock'),
          random: _ScriptedRandom(const []),
        );
        const source = '{{model}}/{{input}}/{{maxPrompt}}/{{maxResponse}}';
        for (var attempt = 0; attempt < 3; attempt++) {
          expect(expandMacros(source, context), 'model/text/100/20');
        }
        for (final field in [MacroValue.model, MacroValue.input]) {
          expect(
            _expand(
              '{{$field}}',
              context.withValues({field: 'a' * (1024 * 1024 + 1)}),
            ),
            '{{$field}}',
          );
        }
      },
    );
  });

  group('existing safe conditions and variable macros', () {
    test(
      'EJS chooses a branch before expanding request or variable macros',
      () {
        const source =
            '<% if (enabled) { %>{{model}}: {{input}} {{getvar::name}}'
            '<% } else { %>{{setvar::ignored::value}}{{roll::6}}<% } %>';
        final resolver = _RecordingVariables();
        expect(
          expandMacros(
            source,
            _context(
              values: {MacroValue.model: 'model', MacroValue.input: '输入'},
            ),
            variables: resolver,
            templateVariables: const {'enabled': true},
          ),
          'model: 输入 旅人',
        );
        expect(resolver.calls.single.$1, 'getvar');
        expect(resolver.calls.single.$2, ['name']);
      },
    );

    test('EJS false branches, comparisons and getvar are deterministic', () {
      const source =
          '<% if (getvar("limit") >= 2 && enabled) { %>'
          '{{maxPrompt}}<% } else { %>{{maxResponse}}<% } %>';
      final context = _context(
        values: {MacroValue.maxPrompt: '100', MacroValue.maxResponse: '20'},
      );
      expect(
        expandMacros(
          source,
          context,
          templateVariables: const {'limit': 2, 'enabled': true},
        ),
        '100',
      );
      expect(
        expandMacros(
          source,
          context,
          templateVariables: const {'limit': 1, 'enabled': true},
        ),
        '20',
      );
      expect(
        expandMacros(
          source,
          context,
          templateVariables: const {'limit': 2, 'enabled': false},
        ),
        '20',
      );
    });

    test(
      'variable macro arguments may use the supplied input without mutation',
      () {
        final resolver = _RecordingVariables();
        expect(
          expandMacros(
            '{{getvar::{{input}}}}',
            _context(values: {MacroValue.input: 'name'}),
            variables: resolver,
          ),
          '旅人',
        );
        expect(resolver.calls.single.$1, 'getvar');
        expect(resolver.calls.single.$2, ['name']);
        expect(_expand('{{getvar::name}}'), '{{getvar::name}}');
      },
    );

    test('unsupported code and conditional syntax remain text', () {
      for (final source in [
        '<%= (() => 1)() %>',
        '<% while (true) { %>loop<% } %>',
        '<% if (true) { %>unclosed',
        "<%= getvar('__proto__') %>",
        '{{if true}}yes{{else}}no{{/if}}',
      ]) {
        expect(
          expandMacros(source, _context(), templateVariables: const {}),
          source,
        );
      }
    });
  });

  group('formatting helpers', () {
    test('comments and noop produce nothing', () {
      expect(_expand('甲{{// 给作者的备注 {{char}}}}乙'), '甲乙');
      expect(_expand('甲{{comment::备注}}{{noop}}乙'), '甲乙');
    });

    test('newline and space repeat on request, within a limit', () {
      expect(_expand('甲{{newline}}乙'), '甲\n乙');
      expect(
        _expand('甲{{newline::2}}乙{{space::3}}丙{{space}}丁'),
        '甲\n\n乙   丙 丁',
      );
      expect(_expand('{{space::0}}{{space::-4}}'), '');
      expect(_expand('{{space::100000}}'), ' ' * 256);
    });

    test('trim removes itself and the line breaks around it', () {
      expect(_expand('甲\n\n{{trim}}\r\n\n乙'), '甲乙');
      expect(_expand('{{TRIM}}\n甲 {{trim}} 乙'), '甲  乙');
    });

    test('reverse works on whole characters', () {
      expect(_expand('{{reverse::青禾😀}}'), '😀禾青');
      expect(_expand('{{reverse:{{char}}}}'), '禾青');
    });
  });

  group('random, pick and roll', () {
    test('random chooses one item of either list form', () {
      String at(int roll, String text) =>
          _expand(text, _context(rolls: [roll]));

      expect(at(0, '{{random::晴::雨::雪}}'), '晴');
      expect(at(2, '{{random::晴::雨::雪}}'), '雪');
      expect(at(1, '{{random:晴,雨,雪}}'), '雨');
      expect(at(1, r'{{random:晴,有风\,有雨}}'), '有风,有雨');
      expect(at(1, '{{random::{{user}}::{{char}}在{{random::家::店}}}}'), '青禾在店');
      expect(at(0, '{{random}}'), '');
    });

    test('pick keeps its choice for the same conversation and text', () {
      const text = '{{pick::晴::雨::雪::雾::霜::露}}，{{pick::晴::雨::雪::雾::霜::露}}';
      final first = _expand(text);
      expect(_expand(text, _context(rolls: [5])), first);
      expect(first.split('，'), everyElement(isIn('晴雨雪雾霜露'.split(''))));
      final others = {
        for (var index = 0; index < 32; index++)
          _expand(text, _context(seed: 'chat-$index')),
      };
      expect(others.length, greaterThan(1));
    });

    test('roll adds dice and a modifier', () {
      String roll(String formula, [List<int> rolls = const [0]]) =>
          _expand('{{roll::$formula}}', _context(rolls: rolls));

      expect(roll('6'), '1');
      expect(roll('d6', [5]), '6');
      expect(roll('2d4+3', [3, 1]), '9');
      expect(roll('1D6-2'), '-1');
      expect(_expand('{{roll:1d6}} {{roll 1d6}}'), '1 1');
      for (final invalid in [
        '',
        'abc',
        '0',
        '0d6',
        '101d6',
        '1d0',
        '1d1000001',
      ]) {
        expect(roll(invalid), '', reason: invalid);
      }
    });

    test('unscripted results stay inside their range', () {
      final context = _context(scripted: false);
      for (var index = 0; index < 50; index++) {
        expect(
          int.parse(_expand('{{roll::2d6}}', context)),
          inInclusiveRange(2, 12),
        );
        expect(_expand('{{random::甲::乙}}', context), isIn(['甲', '乙']));
      }
    });

    test('a repeatable context gives the same results every time', () {
      const text = '{{random::甲::乙::丙::丁}}{{roll::1d1000}}{{roll::1d1000}}';
      String once(String seed) => _expand(
        text,
        _context(scripted: false, repeatable: true, seed: seed),
      );

      expect(once('chat-1'), once('chat-1'));
      expect(
        {for (var index = 0; index < 16; index++) once('chat-$index')}.length,
        greaterThan(1),
      );
    });
  });

  group('time', () {
    test('formats the injected local time', () {
      expect(
        _expand('{{time}}|{{isotime}}|{{date}}|{{isodate}}|{{weekday}}'),
        '07:05|07:05|2026年3月9日|2026-03-09|星期一',
      );
      expect(
        _expand('{{weekday}}', _context(now: DateTime(2026, 3, 15, 23, 59))),
        '星期日',
      );
    });

    test('shifts the clock to a UTC offset in both spellings', () {
      final context = _context(now: DateTime.utc(2026, 3, 9, 20, 30));
      expect(_expand('{{time::UTC+8}}', context), '04:30');
      expect(_expand('{{time_UTC-5}}', context), '15:30');
      expect(_expand('{{time::utc+0}}', context), '20:30');
      expect(_expand('{{time::东京}}', context), '20:30');
    });
  });

  group('rewriting values', () {
    test('each macro of the text has its value rewritten once', () {
      String mark(String value) => '<$value>';
      expect(
        expandMacros('{{char}}与{{user}}', _context(), onValue: mark),
        '<青禾>与<旅人>',
      );
      // Macros inside a value belong to that value.
      expect(
        expandMacros(
          '{{description}}',
          _context(values: {'description': '{{char}}的设定'}),
          onValue: mark,
        ),
        '<青禾的设定>',
      );
      // Text around the macros and unknown ones stay as written.
      expect(
        expandMacros('a.b {{unknown}}', _context(), onValue: mark),
        'a.b {{unknown}}',
      );
    });
  });

  group('limits', () {
    test('leaves macros nested too deeply as written', () {
      var text = '{{char}}';
      for (var level = 0; level < 40; level++) {
        text = '{{random::$text}}';
      }
      // Thirteen levels are resolved; the rest is handed on unchanged.
      expect(_expand(text), "${'{{random::' * 27}{{char}}${'}}' * 27}");
    });

    test('stops expanding after a fixed amount of work', () {
      final result = _expand('{{char}}' * 20000);
      expect(result, startsWith('青禾' * 16384));
      expect(result, endsWith('{{char}}'));
    });

    test('bounds the output of values that multiply each other', () {
      final names = MacroValue.aliases.values.toSet().toList();
      final values = {
        for (var index = 0; index < names.length; index++)
          names[index]: index + 1 < names.length
              ? '{{${names[index + 1]}}}' * 64
              : '字' * 4096,
      };
      final result = _expand('{{${names.first}}}', _context(values: values));
      expect(result.length, lessThan(8 * 1024 * 1024));
    });
  });
}
