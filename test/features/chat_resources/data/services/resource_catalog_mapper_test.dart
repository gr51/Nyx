// 验证目录版本严格迁移、新正则字段的键约束及备份中的来源保真。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_identity.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_script_source.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

final _source = RegexScriptSource(
  document: jsonEncode({
    'scriptName': '原名',
    'findRegex': '/a/g',
    'replaceString': 'b',
    'placement': [3, 1, 77, 6],
    'scriptType': 'PRESET',
    'future': {'nested': [null, 4, '值']},
  }),
  fallbackName: '来源名称',
);

ResourceCatalogSnapshot _snapshot() => ResourceCatalogSnapshot(
  revision: 1,
  regexRules: [
    RegexRule(
      id: 'r', name: '本地名', revision: 1, pattern: '/a/g', replacement: 'b',
      scriptPlacements: const [
        RegexScriptPlacement.slashCommand,
        RegexScriptPlacement.userInput,
        RegexScriptPlacement.reasoning,
      ],
      scriptType: RegexScriptType.preset,
      scriptSource: _source,
    ),
  ],
);

Map<String, dynamic> _document() => jsonDecode(
  utf8.decode(ResourceCatalogMapper.encode(_snapshot())),
) as Map<String, dynamic>;

List<int> _bytes(Map<String, dynamic> document) => utf8.encode(jsonEncode(document));

void main() {
  test('v5 v6 and v7 read their exact old regex keys and write as v10', () {
    for (final version in [5, 6, 7]) {
      final old = _document()..['version'] = version;
      final rule = (old['regexRules'] as List).single as Map<String, dynamic>;
      rule
        ..remove('scriptPlacements')
        ..remove('scriptType')
        ..remove('scriptSource');
      if (version == 5) {
        rule.remove('literalReplacement');
      }
      final loaded = ResourceCatalogMapper.decode(_bytes(old));
      final migrated = loaded.regexRules.single;
      expect(migrated.scriptType, RegexScriptType.global);
      expect(migrated.scriptSource, isNull);
      expect(migrated.scriptPlacements, [
        RegexScriptPlacement.slashCommand,
        RegexScriptPlacement.userInput,
        RegexScriptPlacement.reasoning,
      ]);
      final written = jsonDecode(utf8.decode(ResourceCatalogMapper.encode(loaded)))
          as Map<String, dynamic>;
      expect(written['version'], 11);
      final writtenRule = (written['regexRules'] as List).single;
      expect(writtenRule.containsKey('scriptSource'), isTrue);
    }
  });

  test('v1 through v4 retain their fixed-width regex migration', () {
    for (final version in [1, 2, 3, 4]) {
      final old = _document()
        ..['version'] = version
        ..['regexRules'] = [
          {
            'id': 'legacy', 'name': '旧规则', 'revision': 1,
            'pattern': 'a', 'replacement': r'$1', 'enabled': true, 'order': 0,
          },
        ];
      if (version == 1) {
        old['plugins'] = old.remove('quickPhrases');
      }
      final migrated = ResourceCatalogMapper.decode(_bytes(old)).regexRules.single;
      expect(migrated.pattern, '/a/gs');
      expect(migrated.literalReplacement, isTrue);
      expect(migrated.scope, RegexScope.prompt);
      expect(migrated.scriptPlacements, [RegexScriptPlacement.userInput]);
      expect(migrated.scriptSource, isNull);
    }
  });

  test('regex v8 retains ordered unsafe targets and source when writing v10', () {
    final encoded = _bytes(_document()..['version'] = 8);
    final loaded = ResourceCatalogMapper.decode(encoded);
    expect(loaded.regexRules.single, _snapshot().regexRules.single);
    final written = jsonDecode(utf8.decode(ResourceCatalogMapper.encode(loaded)))
        as Map<String, dynamic>;
    expect(written['version'], 11);
    final rule = (written['regexRules'] as List).single as Map<String, dynamic>;
    expect(rule['scriptPlacements'], ['slashCommand', 'userInput', 'reasoning']);
    expect(rule['placements'], ['slashCommand', 'userInput', 'reasoning']);
    expect(rule['scriptSource']['document'], _source.document);
    expect(rule['scriptSource']['fallbackName'], '来源名称');
  });

  test('versions reject keys outside their exact schemas', () {
    final latest = _document();
    final incomplete = _document();
    ((incomplete['regexRules'] as List).single as Map).remove('scriptSource');
    expect(
      () => ResourceCatalogMapper.decode(_bytes(incomplete)),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.corrupt,
      )),
    );

    final projectionMismatch = _document();
    ((projectionMismatch['regexRules'] as List).single as Map)['placements'] = ['aiOutput'];
    expect(
      () => ResourceCatalogMapper.decode(_bytes(projectionMismatch)),
      throwsA(isA<ResourceCatalogException>()),
    );

    final legacyWithNewKey = latest..['version'] = 7;
    expect(
      () => ResourceCatalogMapper.decode(_bytes(legacyWithNewKey)),
      throwsA(isA<ResourceCatalogException>()),
    );
  });

  test('native bundles preserve regex source while fresh copies are disabled', () {
    final decoded = ResourceBundleMapper.decode(ResourceBundleMapper.encode(_snapshot()));
    final rule = decoded.regexRules.single;
    expect(rule.scriptSource, _source);
    expect(rule.scriptPlacements, _snapshot().regexRules.single.scriptPlacements);
    final bundle = jsonDecode(utf8.decode(ResourceBundleMapper.encode(_snapshot())))
        as Map<String, dynamic>;
    expect(bundle['catalogVersion'], 11);
    final copy = freshBundleDrafts(decoded, ResourceCatalogSnapshot())
        .whereType<RegexRule>().single;
    expect(copy.enabled, isFalse);
    expect(copy.scriptSource, _source);
    expect(copy.scriptType, rule.scriptType);
    expect(copy.scriptPlacements, rule.scriptPlacements);
  });

  test('malformed source is invalid on save and corrupt on read', () {
    const malformed = RegexScriptSource(document: '{', fallbackName: '来源');
    final rule = _snapshot().regexRules.single.copyWith(
      scriptSource: () => malformed,
    );
    expect(
      () => ResourceCatalogMapper.encode(ResourceCatalogSnapshot(
        revision: 1, regexRules: [rule],
      )),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.invalid,
      )),
    );
    final document = _document();
    final rawRule = (document['regexRules'] as List).single as Map<String, dynamic>;
    rawRule['scriptSource'] = {'document': '{', 'fallbackName': '来源'};
    expect(
      () => ResourceCatalogMapper.decode(_bytes(document)),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.corrupt,
      )),
    );
    rawRule['scriptSource'] = {
      'document': ''.padRight(ResourceCatalogLimits.regexSourceBytes + 1, 'x'),
      'fallbackName': '来源',
    };
    expect(
      () => ResourceCatalogMapper.decode(_bytes(document)),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.tooLarge,
      )),
    );
  });

  test('catalog parser retains its exact depth limit and failure classes', () {
    Object? nested = 0;
    for (var depth = 0; depth < 7; depth++) {
      nested = [nested];
    }
    final boundary = {'unknown': nested};
    expect(
      ResourceCatalogMapper.decodeJson(utf8.encode(jsonEncode(boundary))),
      boundary,
    );
    expect(
      () => ResourceCatalogMapper.decodeJson(
        utf8.encode(jsonEncode({'unknown': [nested]})),
      ),
      throwsA(isA<ResourceCatalogException>().having(
        (error) => error.issue, 'issue', ResourceCatalogIssue.tooLarge,
      )),
    );
    for (final source in [
      '{"a":1,"a":2}',
      '{"a":[}',
      '{"a":1e999}',
      '{"a":-1e999}',
    ]) {
      expect(
        () => ResourceCatalogMapper.decodeJson(utf8.encode(source)),
        throwsA(isA<ResourceCatalogException>().having(
          (error) => error.issue, 'issue', ResourceCatalogIssue.corrupt,
        )),
      );
    }
  });
}
