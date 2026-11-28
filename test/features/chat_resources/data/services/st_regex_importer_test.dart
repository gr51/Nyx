// 验证 SillyTavern 正则脚本的读取：单个与成组、作用对象与范围的换算、宏与深度、无效与过长脚本的处理。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';

List<RegexRule> _import(Object? json, {String name = '文件名'}) {
  var next = 0;
  return importStRegexScripts(
    utf8.encode(jsonEncode(json)),
    name: name,
    newId: () => 'id-${next++}',
  );
}

Map<String, Object?> _script([Map<String, Object?> extra = const {}]) => {
  'scriptName': '去掉思考',
  'findRegex': '/<think>.*?</think>/gs',
  'replaceString': '',
  'placement': [2],
  ...extra,
};

Matcher _fails(ResourceImportIssue issue) => throwsA(
  isA<ResourceImportException>().having((error) => error.issue, 'issue', issue),
);

void main() {
  test('one exported script becomes one rule', () {
    final rule = _import(
      _script({
        'id': 'ignored-upstream-id',
        'trimStrings': ['"', '', '"', 7],
        'disabled': false,
        'markdownOnly': true,
        'promptOnly': false,
        'runOnEdit': true,
        'substituteRegex': 0,
        'minDepth': null,
        'maxDepth': 2,
      }),
    ).single;

    expect(
      rule,
      RegexRule(
        id: 'id-0',
        name: '去掉思考',
        pattern: '/<think>.*?</think>/gs',
        replacement: '',
        trimStrings: const ['"'],
        placements: const [RegexPlacement.aiOutput],
        scope: RegexScope.display,
        runOnEdit: true,
        maxDepth: 2,
        scriptSource: rule.scriptSource,
      ),
    );
    expect(checkRegexRule(rule), isNull);
  });

  test('accepts a large frontend template replacement from a community script', () {
    final replacement = ''.padRight(267994, 'x');
    final rule = _import(_script({'replaceString': replacement})).single;

    expect(rule.replacement, replacement);
    expect(rule.scriptSource?.document, contains(replacement));
  });

  test(
    'a list of scripts becomes as many rules, each with its own identity',
    () {
      final rules = _import([
        _script(),
        _script({'scriptName': '  '}),
        'not a script',
        _script({'scriptName': '第三条'}),
      ]);
      expect(rules.map((rule) => rule.id), ['id-0', 'id-1', 'id-2']);
      // A script without a name of its own takes the file's.
      expect(rules.map((rule) => rule.name), ['去掉思考', '文件名', '第三条']);
    },
  );

  test(
    'only executable texts enter the legacy placement projection',
    () {
      List<RegexPlacement> placements(Object? value) =>
          _import(_script({'placement': value})).single.placements;
      expect(placements([1, 2, 5]), [
        RegexPlacement.userInput,
        RegexPlacement.aiOutput,
        RegexPlacement.worldInfo,
      ]);
      expect(placements([1, 2, 3, 5, 6]), RegexPlacement.values);
      // Sendas (4) stays in opaque source; slash (3) and reasoning (6) are now executable.
      expect(placements([3, 4, 6, 2, 2]), [
        RegexPlacement.slashCommand,
        RegexPlacement.reasoning,
        RegexPlacement.aiOutput,
      ]);
      expect(placements([3]), [RegexPlacement.slashCommand]);
      expect(placements([4]), isEmpty);
      expect(placements(null), isEmpty);
    },
  );

  test('the two only-switches choose what a rule rewrites', () {
    RegexScope scope(bool? display, bool? prompt) =>
        _import(_script({'markdownOnly': display, 'promptOnly': prompt}))
            .single
            .scope;
    expect(scope(null, null), RegexScope.message);
    expect(scope(false, false), RegexScope.message);
    expect(scope(true, false), RegexScope.display);
    expect(scope(false, true), RegexScope.prompt);
    expect(scope(true, true), RegexScope.displayAndPrompt);
  });

  test(
    'the retired display placement is read the way SillyTavern migrates it',
    () {
      final alone = _import(
        _script({
          'placement': [0],
        }),
      ).single;
      expect(alone.scope, RegexScope.displayAndPrompt);
      expect(alone.placements, [
        RegexPlacement.userInput,
        RegexPlacement.aiOutput,
        RegexPlacement.worldInfo,
      ]);

      final withOthers = _import(
        _script({
          'placement': [0, 1],
        }),
      ).single;
      expect(withOthers.scope, RegexScope.displayAndPrompt);
      expect(withOthers.placements, [RegexPlacement.userInput]);
    },
  );

  test('macro handling, depths and the switches carry over', () {
    RegexRule read(Map<String, Object?> extra) =>
        _import(_script(extra)).single;
    expect(read({'substituteRegex': 1}).macroMode, RegexMacroMode.raw);
    expect(read({'substituteRegex': true}).macroMode, RegexMacroMode.raw);
    expect(read({'substituteRegex': 2}).macroMode, RegexMacroMode.escaped);
    expect(read({'substituteRegex': false}).macroMode, RegexMacroMode.none);

    final depths = read({'minDepth': -1, 'maxDepth': 123456});
    expect(depths.minDepth, isNull);
    expect(depths.maxDepth, ResourceCatalogLimits.regexDepth);
    expect(read({'minDepth': 0}).minDepth, 0);

    expect(read({'disabled': true}).enabled, isFalse);
    expect(read({}).enabled, isTrue);
    expect(read({}).runOnEdit, isFalse);
  });

  test('a pattern that does not compile arrives switched off', () {
    final broken = _import(_script({'findRegex': '/(/g'})).single;
    expect(broken.enabled, isFalse);
    expect(broken.pattern, '/(/g');
    expect(checkRegexRule(broken), isNull);
    // With macros in it, only a conversation can tell.
    expect(
      _import(_script({'findRegex': '/({{char}}/g', 'substituteRegex': 1}))
          .single
          .enabled,
      isTrue,
    );
  });

  test('macro patterns with invalid slash flags arrive disabled', () {
    for (final pattern in ['/{{char}}/z', '/{{char}}/gg', '/{{char}}/gy']) {
      final rule = _import(
        _script({'findRegex': pattern, 'substituteRegex': 1}),
      ).single;
      expect(rule.enabled, isFalse, reason: pattern);
    }
    final validMacro = _import(
      _script({'findRegex': '/{{char}}/g', 'substituteRegex': 1}),
    ).single;
    expect(validMacro.enabled, isTrue);
  });

  test('what is no script is not recognized', () {
    for (final json in [
      <String, Object?>{},
      <Object?>[],
      {'entries': <String, Object?>{}},
      _script({'findRegex': ''}),
      _script({'findRegex': 7}),
      _script({'replaceString': 7}),
      'text',
    ]) {
      expect(() => _import(json), _fails(ResourceImportIssue.unrecognized));
    }
    expect(
      () => importStRegexScripts(const [0x7b], name: 'a'),
      _fails(ResourceImportIssue.unreadable),
    );
  });

  test('oversized scripts are left out, and say so when none remain', () {
    final long = _script({
      'findRegex': ''.padRight(ResourceCatalogLimits.pattern + 1, 'a'),
    });
    final wordy = _script({
      'replaceString': ''.padRight(ResourceCatalogLimits.replacement + 1, 'b'),
    });
    expect(() => _import([long, wordy]), _fails(ResourceImportIssue.tooLarge));
    expect(_import([long, _script()]).single.name, '去掉思考');
  });

  test('oversized script lists fail instead of silently truncating', () {
    expect(
      () => _import([
        for (var index = 0; index <= ResourceCatalogLimits.resourcesPerKind; index++)
          _script({'scriptName': '$index'}),
      ]),
      _fails(ResourceImportIssue.tooLarge),
    );
    expect(_import([
      for (var index = 0; index < ResourceCatalogLimits.resourcesPerKind; index++)
        _script({'scriptName': '$index'}),
    ]), hasLength(ResourceCatalogLimits.resourcesPerKind));
  });

  test('import byte boundary counts the whole file including whitespace', () {
    final document = utf8.encode(jsonEncode(_script()));
    final fit = [
      ...document,
      ...List.filled(ResourceCatalogLimits.regexImportBytes - document.length, 32),
    ];
    expect(importStRegexScripts(fit, name: '边界'), hasLength(1));
    expect(
      () => importStRegexScripts([...fit, 32], name: '边界'),
      _fails(ResourceImportIssue.tooLarge),
    );
  });

  test('invalid UTF-8, duplicate keys and nonfinite JSON are unreadable', () {
    for (final bytes in [
      [0xc3, 0x28],
      utf8.encode('{"findRegex":"a","findRegex":"b"}'),
      utf8.encode('{"findRegex":"a","future":1e999}'),
    ]) {
      expect(
        () => importStRegexScripts(bytes, name: '来源'),
        _fails(ResourceImportIssue.unreadable),
      );
    }
  });

  test('opaque source and trim limits refuse oversized unknown data', () {
    for (final fields in <Map<String, Object?>>[
      {'future': ''.padRight(ResourceCatalogLimits.regexSourceBytes, '值')},
      {'trimStrings': List.filled(ResourceCatalogLimits.trimStrings + 1, 'x')},
      {'trimStrings': [''.padRight(ResourceCatalogLimits.trimString + 1, 'x')]},
      {'future': List.filled(ResourceCatalogLimits.regexSourceItems + 1, null)},
    ]) {
      expect(
        () => _import(_script(fields)),
        _fails(ResourceImportIssue.tooLarge),
      );
    }
    final trims = [
      for (var index = 0; index < ResourceCatalogLimits.trimStrings; index++)
        '$index'.padRight(ResourceCatalogLimits.trimString, 'x'),
    ];
    final rule = _import(_script({'trimStrings': trims})).single;
    expect(rule.trimStrings, trims);
  });
}
