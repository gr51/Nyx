// 用真实临时目录验证资源冷读、旧版预设与世界书升级、修订竞争及不可读原文件保护。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_file_store.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_importer.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

import '../../../../support/preset_fixtures.dart';

final _preset = presetWithMain('p', '简短回应', name: '旁白');
final _rule = RegexRule(
  id: 'r',
  name: '编号',
  pattern: r'/(\d{2})/g',
  replacement: r'#$1',
  trimStrings: const ['0'],
  placements: const [RegexPlacement.aiOutput, RegexPlacement.worldInfo],
  scope: RegexScope.displayAndPrompt,
  runOnEdit: true,
  macroMode: RegexMacroMode.escaped,
  minDepth: 1,
  maxDepth: 4,
);
final _entry = WorldbookEntry(
  id: 'e',
  name: '钟楼',
  keys: const ['钟楼'],
  secondaryKeys: const ['夜'],
  logic: WorldbookKeyLogic.andAll,
  content: '钟声响了。',
  order: 30,
  position: WorldbookPosition.atDepth,
  depth: 1,
  role: PromptRole.user,
  probability: 80,
  matchWholeWords: true,
  scanDepth: 5,
  preventRecursion: true,
  group: '地点',
  groupWeight: 20,
);

Future<ResourceCatalogIssue?> _outcome(
  Future<ResourceCatalogSnapshot> op,
) async {
  try {
    await op;
    return null;
  } on ResourceCatalogException catch (error) {
    return error.issue;
  }
}

void main() {
  late Directory directory;
  LocalResourceCatalogRepository open() =>
      LocalResourceCatalogRepository(directoryProvider: () async => directory);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-resource-catalog-');
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('四类资源冷读，改名保留引用，删除清除默认', () async {
    final repo = open();
    expect((await repo.load()).revision, 0);
    final original = (await repo.create(_preset)).presets.single;
    await repo.create(Worldbook(id: 'b', name: '地点', entries: [_entry]));
    await repo.create(_rule);
    final created = await repo.create(
      const QuickPhrase(id: 'q', name: '问候', actionName: '招手', text: '你好。'),
    );
    await repo.setDefaultPreset(
      original.id,
      expectedRevision: created.revision,
    );
    await repo.update(
      presetWithMain(
        original.id,
        '分段回应',
        name: '新旁白',
        revision: original.revision,
      ),
    );

    final cold = await open().read();
    final edited = cold.presets.single;
    expect([edited.name, edited.prompts.first.content], ['新旁白', '分段回应']);
    expect(
      edited,
      presetWithMain('p', '分段回应', name: '新旁白', revision: edited.revision),
    );
    expect(edited.revision, greaterThan(original.revision));
    expect(cold.defaultPresetId, original.id);
    expect(cold.worldbooks.single.entries, [_entry]);
    expect(cold.worldbooks.single.name, '地点');
    expect(cold.regexRules.single, _rule.withRevision(3));
    expect(cold.quickPhrases.single.text, '你好。');

    await open().delete(edited);
    final after = await open().load();
    expect(after.defaultPresetId, isNull);
    expect(after.presets, isEmpty);
    expect(after.quickPhrases.single.id, 'q');
  });

  test('v1 plugins 只迁为短语，读取不改旧字节，正常修改才写新版', () async {
    final snapshot = ResourceCatalogSnapshot(
      revision: 7,
      quickPhrases: const [
        QuickPhrase(
          id: 'phrase-old',
          name: '原短语',
          revision: 7,
          actionName: '插入',
          text: '保留原文',
        ),
      ],
    );
    final document = jsonDecode(
      utf8.decode(ResourceCatalogMapper.encode(snapshot)),
    ) as Map<String, dynamic>;
    document['version'] = 1;
    document['plugins'] = document.remove('quickPhrases');
    final original = utf8.encode(jsonEncode(document));
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    await file.writeAsBytes(original, flush: true);
    final restored = await open().load();
    expect(restored.quickPhrases.single.id, 'phrase-old');
    expect(restored.quickPhrases.single.revision, 7);
    expect(restored.quickPhrases.single.text, '保留原文');
    expect(listEquals(await file.readAsBytes(), original), isTrue);
    expect((await open().load()).quickPhrases.single.text, '保留原文');
    await open().create(_preset);
    final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
    expect(written['version'], ResourceCatalogMapper.version);
    expect(written.containsKey('plugins'), isFalse);
    expect(written['quickPhrases'], document['plugins']);
    expect(written.containsKey('pluginGrants'), isFalse);
  });

  test('旧版预设的系统指令升级为主提示后的独立条目，读取不改旧字节', () async {
    final document = jsonDecode(
      utf8.decode(
        ResourceCatalogMapper.encode(ResourceCatalogSnapshot(revision: 4)),
      ),
    ) as Map<String, dynamic>;
    document['version'] = 2;
    document['defaultPresetId'] = 'old';
    document['presets'] = [
      {'id': 'old', 'name': '旧预设', 'revision': 4, 'systemPrompt': '只用短句。'},
    ];
    final original = utf8.encode(jsonEncode(document));
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    await file.writeAsBytes(original, flush: true);

    final restored = await open().load();
    final preset = restored.presets.single;
    expect([preset.id, preset.name, preset.revision], ['old', '旧预设', 4]);
    expect(restored.defaultPresetId, 'old');
    final standard = standardPresetPrompts();
    expect(preset.prompts.first, standard.first);
    expect(preset.prompts[1].slot, isNull);
    expect(preset.prompts[1].content, '只用短句。');
    expect(preset.prompts.skip(2), standard.skip(1));
    expect(checkPreset(preset), isNull);
    expect(listEquals(await file.readAsBytes(), original), isTrue);

    await open().update(preset.copyWith(name: '新名字'));
    final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
    expect(written['version'], ResourceCatalogMapper.version);
    final cold = (await open().load()).presets.single;
    expect(cold.name, '新名字');
    expect(cold.prompts, preset.prompts);
  });

  test('旧版世界书的词条补上默认设置，读取不改旧字节', () async {
    final document = jsonDecode(
      utf8.decode(
        ResourceCatalogMapper.encode(
          ResourceCatalogSnapshot(
            revision: 6,
            presets: [_preset.withRevision(6)],
          ),
        ),
      ),
    ) as Map<String, dynamic>;
    document['version'] = 3;
    for (final preset in (document['presets'] as List).cast<Map>()) {
      preset.remove('stSource');
      preset.remove('contextTokens');
    }
    document['worldbooks'] = [
      {
        'id': 'old',
        'name': '旧书',
        'revision': 6,
        'entries': [
          {
            'id': 'e',
            'keys': ['钟楼'],
            'content': '钟声响了。',
            'constant': false,
            'enabled': false,
          },
        ],
      },
    ];
    final original = utf8.encode(jsonEncode(document));
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    await file.writeAsBytes(original, flush: true);

    final restored = await open().load();
    final book = restored.worldbooks.single;
    expect([book.id, book.name, book.revision], ['old', '旧书', 6]);
    expect(book.entries, [
      WorldbookEntry(
        id: 'e',
        keys: const ['钟楼'],
        content: '钟声响了。',
        enabled: false,
      ),
    ]);
    // Presets of that version are already in today's form.
    expect(restored.presets.single, _preset.withRevision(6));
    expect(listEquals(await file.readAsBytes(), original), isTrue);

    await open().update(book.copyWith(entries: [_entry]));
    final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
    expect(written['version'], ResourceCatalogMapper.version);
    expect((await open().load()).worldbooks.single.entries, [_entry]);
  });

  test('v5 正则继续代入分组，读取后以新版写回', () async {
    final rule = RegexRule(
      id: 'v5',
      name: '分组',
      revision: 1,
      pattern: '/(cat)/',
      replacement: r'$1',
    );
    final document = jsonDecode(
      utf8.decode(
        ResourceCatalogMapper.encode(
          ResourceCatalogSnapshot(revision: 1, regexRules: [rule]),
        ),
      ),
    ) as Map<String, dynamic>;
    document['version'] = 5;
    final storedRule = (document['regexRules'] as List).single as Map;
    storedRule
      ..remove('scriptPlacements')
      ..remove('scriptType')
      ..remove('scriptSource')
      ..remove('literalReplacement');
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    final bytes = utf8.encode(jsonEncode(document));
    await file.writeAsBytes(bytes, flush: true);
    expect((await open().load()).regexRules.single, rule);
    expect(listEquals(await file.readAsBytes(), bytes), isTrue);
    await open().update(rule.copyWith(name: '更新'));
    final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
    expect(written['version'], ResourceCatalogMapper.version);
    expect(written['regexRules'].single['literalReplacement'], isFalse);
  });

  test('旧版正则规则升级为等价的表达式，读取不改旧字节', () async {
    final document = jsonDecode(
      utf8.decode(
        ResourceCatalogMapper.encode(ResourceCatalogSnapshot(revision: 7)),
      ),
    ) as Map<String, dynamic>;
    document['version'] = 4;
    document['regexRules'] = [
      {
        'id': 'old',
        'name': '旧规则',
        'revision': 7,
        'pattern': 'do.k',
        'replacement': 'pier',
        'enabled': false,
        'order': 3,
      },
    ];
    final original = utf8.encode(jsonEncode(document));
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    await file.writeAsBytes(original, flush: true);

    final rule = (await open().load()).regexRules.single;
    // It rewrote what was sent of the user's messages, every match of it.
    expect(
      rule,
      RegexRule(
        id: 'old',
        name: '旧规则',
        revision: 7,
        pattern: '/do.k/gs',
        replacement: 'pier',
        literalReplacement: true,
        placements: const [RegexPlacement.userInput],
        scope: RegexScope.prompt,
        enabled: false,
      ),
    );
    expect(listEquals(await file.readAsBytes(), original), isTrue);

    await open().update(rule.copyWith(enabled: true));
    final written = jsonDecode(utf8.decode(await file.readAsBytes())) as Map;
    expect(written['version'], ResourceCatalogMapper.version);
    expect((await open().load()).regexRules.single.pattern, '/do.k/gs');
  });

  test('新旧短语字段不能混用，损坏目录原字节不覆盖', () async {
    final document = jsonDecode(
      utf8.decode(ResourceCatalogMapper.encode(ResourceCatalogSnapshot())),
    ) as Map<String, dynamic>;
    document['plugins'] = [];
    final original = utf8.encode(jsonEncode(document));
    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    await file.writeAsBytes(original, flush: true);
    expect(await _outcome(open().load()), ResourceCatalogIssue.corrupt);
    expect(
      await _outcome(open().create(_preset)),
      ResourceCatalogIssue.corrupt,
    );
    expect(listEquals(await file.readAsBytes(), original), isTrue);
  });

  test('不同仓库实例不能覆盖同一旧资源或旧目录修订', () async {
    final a = open(), b = open();
    final old = (await a.create(_preset)).presets.single;
    Preset edit(String name) => old.copyWith(name: name);
    final edits = await Future.wait([
      _outcome(a.update(edit('甲'))),
      _outcome(b.update(edit('乙'))),
    ]);
    expect(edits, unorderedEquals([null, ResourceCatalogIssue.conflict]));
    expect(
      (await open().load()).presets.single.name,
      edits.first == null ? '甲' : '乙',
    );
    expect(await _outcome(b.delete(old)), ResourceCatalogIssue.conflict);

    final before = await a.create(presetWithMain('p2', '暂停', name: '次选'));
    final defaults = await Future.wait([
      _outcome(a.setDefaultPreset('p', expectedRevision: before.revision)),
      _outcome(b.setDefaultPreset('p2', expectedRevision: before.revision)),
    ]);
    expect(defaults, unorderedEquals([null, ResourceCatalogIssue.conflict]));
    final after = await open().load();
    expect(after.defaultPresetId, defaults.first == null ? 'p' : 'p2');
    expect(after.revision, before.revision + 1);
  });

  test('导入并冷读超过旧文件上限的社区大型世界书', () async {
    final content = ''.padRight(4000, '界');
    final source = utf8.encode(
      jsonEncode({
        'name': '大世界书',
        'entries': [
          for (var index = 0; index < 542; index++)
            {
              'key': ['词条$index'],
              'content': content,
            },
        ],
      }),
    );
    expect(source.length, lessThan(ResourceCatalogLimits.worldbookSource));
    final worldbook = importStWorldbook(
      source,
      name: '大世界书',
      id: 'large-world',
    );
    expect(
      worldbook.entries.fold<int>(
        0,
        (sum, entry) => sum + entry.content.length,
      ),
      542 * content.length,
    );

    await open().append([worldbook], expectedRevision: 0);

    final file = File.fromUri(
      directory.uri.resolve(ResourceCatalogFileStore.fileName),
    );
    expect(await file.length(), greaterThan(8 * 1024 * 1024));
    final restored = (await open().load()).worldbooks.single;
    expect(restored.entries, hasLength(542));
    expect(restored.entries.last.content, content);
    expect(restored.source?.document, worldbook.source?.document);
  });

  for (final (issue, bytes) in <(ResourceCatalogIssue, List<int> Function())>[
    (ResourceCatalogIssue.corrupt, () => utf8.encode('{"version":1,')),
    (
      ResourceCatalogIssue.unsupported,
      () => utf8.encode(
        jsonEncode({'version': ResourceCatalogMapper.version + 1}),
      ),
    ),
    (
      ResourceCatalogIssue.tooLarge,
      () => Uint8List(ResourceCatalogMapper.maxBytes + 1),
    ),
  ]) {
    test('${issue.name}：加载及写入均失败，原字节不变', () async {
      final original = bytes();
      final file = File.fromUri(
        directory.uri.resolve(ResourceCatalogFileStore.fileName),
      );
      await file.writeAsBytes(original, flush: true);
      expect(await _outcome(open().load()), issue);
      expect(await _outcome(open().create(_preset)), issue);
      expect(listEquals(await file.readAsBytes(), original), isTrue);
    });
  }
}
