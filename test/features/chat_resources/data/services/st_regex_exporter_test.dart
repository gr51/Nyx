// 验证正则脚本全部目标与类型的语义往返，以及本地编辑时对未知来源字段的保留。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_exporter.dart';
import 'package:nyx/features/chat_resources/data/services/st_regex_importer.dart';
import 'package:nyx/features/chat_resources/data/services/st_resource_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_script_source.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

Map<String, Object?> _script([Map<String, Object?> fields = const {}]) => {
  'scriptName': '脚本',
  'findRegex': '/a/g',
  'replaceString': 'b',
  'placement': [1],
  ...fields,
};

RegexRule _read(Map<String, Object?> value, {RegexScriptType? type}) =>
    importStRegexScripts(
      utf8.encode(jsonEncode(value)),
      name: '导入文件',
      scriptType: type,
      newId: () => 'r',
    ).single;

void main() {
  test('every placement and numeric or named type round trips intact', () {
    for (final placement in RegexScriptPlacement.values) {
      for (final type in RegexScriptType.values.where(
        (type) => type != RegexScriptType.unknown,
      )) {
        for (final writtenType in [type.code, type.name.toUpperCase()]) {
          final raw = _script({
            'placement': [placement.code],
            'scriptType': writtenType,
            'future': {'nested': [null, true, 12, '值']},
          });
          final rule = _read(raw);
          expect(rule.scriptPlacements, [placement]);
          expect(rule.scriptType, type);
          expect(rule.canExecute, isTrue);
          expect(exportStRegexScript(rule), raw);
          expect(jsonDecode(utf8.decode(exportStResource(rule))), raw);
        }
      }
    }
  });

  test('scope, macros and unnormalized depths keep original values', () {
    for (final flags in [
      {'markdownOnly': false, 'promptOnly': false},
      {'markdownOnly': true, 'promptOnly': false},
      {'markdownOnly': false, 'promptOnly': true},
      {'markdownOnly': true, 'promptOnly': true},
    ]) {
      for (final macro in [0, 1, 2, true, false, 'future']) {
        for (final depth in [
          null, 0, -1, 2.5, ResourceCatalogLimits.regexDepth + 1,
        ]) {
          final raw = _script({
            ...flags,
            'substituteRegex': macro,
            'minDepth': depth,
            'maxDepth': depth,
          });
          expect(exportStRegexScript(_read(raw)), raw);
        }
      }
    }
  });

  test('unknown types and targets are preserved without granting execution', () {
    for (final type in [-1, 77, 'FUTURE', {'future': true}]) {
      final raw = _script({
        'scriptType': type,
        'placement': [77, 3, 'future', 6, null],
        'future': {'a': [1, {'b': null}]},
      });
      final rule = _read(raw);
      expect(rule.scriptType, RegexScriptType.unknown);
      expect(rule.canExecute, isFalse);
      expect(rule.placements, [
        RegexPlacement.slashCommand,
        RegexPlacement.reasoning,
      ]);
      expect(exportStRegexScript(rule), raw);
    }
  });

  test('editing known fields preserves missing keys and unknown data', () {
    final raw = _script({
      'placement': [1, 99, 3, 'future', 2, 6, null],
      'minDepth': -1,
      'maxDepth': 12,
      'substituteRegex': true,
      'future': {'values': [null, false, 1.25]},
    });
    final edited = _read(raw).copyWith(
      name: '改名',
      replacement: 'c',
      placements: [RegexPlacement.worldInfo],
      minDepth: () => 3,
      maxDepth: () => null,
    );
    final exported = exportStRegexScript(edited);
    expect(exported, {
      ...raw,
      'scriptName': '改名',
      'replaceString': 'c',
      'placement': [5, 99, 'future', null],
      'minDepth': 3,
      'maxDepth': null,
    });
    expect(_read(exported).scriptPlacements, edited.scriptPlacements);
    expect(_read(exported).minDepth, 3);
    expect(_read(exported).maxDepth, isNull);
  });

  test('duplicate known targets keep source until targets are edited', () {
    final raw = _script({'placement': [1, 88, 1, 2, 88]});
    final rule = _read(raw);
    expect(rule.placements, [RegexPlacement.userInput, RegexPlacement.aiOutput]);
    expect(exportStRegexScript(rule), raw);
    final changed = rule.copyWith(placements: [RegexPlacement.worldInfo]);
    expect(exportStRegexScript(changed)['placement'], [5, 88, 88]);
  });

  test('retired placement zero becomes explicit flags after editing', () {
    final raw = _script({'placement': [0]});
    final rule = _read(raw);
    expect(rule.scope, RegexScope.displayAndPrompt);
    expect(rule.placements, [
      RegexPlacement.userInput,
      RegexPlacement.aiOutput,
      RegexPlacement.worldInfo,
    ]);
    expect(exportStRegexScript(rule), raw);
    for (final scope in RegexScope.values) {
      final exported = exportStRegexScript(rule.copyWith(scope: scope));
      expect(_read(exported).scope, scope);
      if (scope != rule.scope) {
        expect(exported['placement'], [1, 2, 5]);
      }
    }
    final edited = rule.copyWith(placements: [RegexPlacement.aiOutput]);
    final exported = exportStRegexScript(edited);
    expect(exported['placement'], [2]);
    expect(_read(exported).scope, RegexScope.displayAndPrompt);
    expect(_read(exported).placements, [RegexPlacement.aiOutput]);
  });

  test('repairing a broken source cannot silently turn it on', () {
    final raw = _script({'findRegex': '/(/g', 'disabled': false});
    final broken = _read(raw);
    expect(broken.enabled, isFalse);
    expect(exportStRegexScript(broken), raw);
    final repaired = exportStRegexScript(broken.copyWith(pattern: '/a/g'));
    expect(repaired['disabled'], isTrue);
    expect(_read(repaired).enabled, isFalse);
    expect(
      _read(exportStRegexScript(broken.copyWith(
        pattern: '/a/g', enabled: true,
      ))).enabled,
      isTrue,
    );
  });

  test('enclosing type overrides are exported as explicit source types', () {
    for (final type in [RegexScriptType.scoped, RegexScriptType.preset]) {
      final rule = _read(_script(), type: type);
      final exported = exportStRegexScript(rule);
      expect(exported['scriptType'], type.code);
      expect(_read(exported).scriptType, type);
    }
  });

  test('native rules export complete fields and literal rules are refused', () {
    final native = RegexRule(
      id: 'native', name: '原生', pattern: '/a/g', replacement: 'b',
      scriptPlacements: RegexScriptPlacement.values,
      scriptType: RegexScriptType.preset,
      scope: RegexScope.prompt,
      macroMode: RegexMacroMode.escaped,
      minDepth: 0, maxDepth: 4,
    );
    final exported = jsonDecode(utf8.decode(exportStResource(native)))
        as Map<String, dynamic>;
    final loaded = _read(exported);
    expect(loaded.scriptPlacements, native.scriptPlacements);
    expect(loaded.scriptType, native.scriptType);
    expect(loaded.macroMode, native.macroMode);
    expect(loaded.scope, native.scope);
    expect(loaded.minDepth, 0);
    expect(loaded.maxDepth, 4);
    final literal = native.copyWith(literalReplacement: true);
    expect(() => exportStRegexScript(literal), throwsArgumentError);
    expect(() => exportStResource(literal), throwsArgumentError);
  });

  test('resource export maps source limits and redacts malformed JSON', () {
    final rule = _read(_script());
    final oversized = rule.copyWith(
      scriptSource: () => RegexScriptSource(
        document: ''.padRight(ResourceCatalogLimits.regexSourceBytes + 1, 'x'),
        fallbackName: '来源',
      ),
    );
    expect(
      () => exportStResource(oversized),
      throwsA(isA<StResourceExportTooLarge>()),
    );
    const secret = 'secret-source-value';
    final malformed = rule.copyWith(
      scriptSource: () => const RegexScriptSource(
        document: '{"findRegex":"$secret",',
        fallbackName: '来源',
      ),
    );
    expect(
      () => exportStResource(malformed),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.toString(),
          'redacted description',
          isNot(contains(secret)),
        ),
      ),
    );
  });
}
