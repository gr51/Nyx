// 用自行合成的 JSON、PNG 和 ZIP 检查内容识别、确定优先级与有界容器嗅探。
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_files.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_limits.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_detector.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';

import '../../../../support/character_card_fixture.dart';

Uint8List _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

Uint8List _pad(Uint8List bytes, int length) =>
    Uint8List.fromList([...bytes, ...List.filled(length - bytes.length, 32)]);

void main() {
  test('三种角色容器只由字节决定，扩展名错误也能预览', () {
    for (final bytes in [
      cardDocument(),
      cardPng(),
      _zip({'card.json': cardDocument()}),
    ]) {
      expect(detectSmartImport(bytes).kind, SmartImportKind.character);
      final preview = parseSmartImport(bytes, fileName: '并非角色.txt');
      expect(preview.characterDraft?.card.name, '测试角色');
      expect(preview.embeddedWorldbookEntries, 1);
    }
  });

  test('最小旧角色、预设、世界书、单条和数组正则', () {
    final cases = <(Object, SmartImportKind)>[
      (cardFields(), SmartImportKind.character),
      ({'prompts': []}, SmartImportKind.preset),
      ({'entries': <String, Object?>{}}, SmartImportKind.worldbook),
      (
        {
          'spec': 'lorebook_v3',
          'data': {'entries': []},
        },
        SmartImportKind.worldbook,
      ),
      ({'scriptName': '替换', 'findRegex': 'x'}, SmartImportKind.regex),
      (
        [
          {'findRegex': 'x', 'replaceString': 'y'},
        ],
        SmartImportKind.regex,
      ),
    ];
    for (final (document, kind) in cases) {
      expect(detectSmartImport(jsonBytes(document)).kind, kind);
    }
  });

  test('本应用短语和整包按 format 优先识别', () {
    expect(
      detectSmartImport(
        QuickPhraseCodec.encode([
          const QuickPhrase(id: 'p', name: '问候', actionName: '问候', text: '你好'),
        ]),
      ).kind,
      SmartImportKind.quickPhrase,
    );
    expect(
      detectSmartImport(ResourceBundleMapper.encode(ResourceCatalogSnapshot()))
          .kind,
      SmartImportKind.resourceBundle,
    );
    expect(
      detectSmartImport(
        jsonBytes({
          'format': QuickPhraseCodec.format,
          'spec': 'chara_card_v3',
          'prompts': [],
          'entries': {},
          'findRegex': 'x',
        }),
      ).kind,
      SmartImportKind.quickPhrase,
    );
    expect(
      detectSmartImport(
        jsonBytes({
          'format': 'future-format',
          'spec': 'chara_card_v3',
          'entries': {},
        }),
      ).kind,
      SmartImportKind.unknown,
    );
  });

  test('角色优先于内嵌资源，预设优先于世界书，世界书优先于正则', () {
    expect(
      detectSmartImport(
        jsonBytes({
          ...cardFields(),
          'prompts': [],
          'entries': {},
          'findRegex': 'x',
        }),
      ).kind,
      SmartImportKind.character,
    );
    expect(
      detectSmartImport(
        jsonBytes({
          'spec': 'chara_card_v3',
          'data': cardFields(),
          'entries': {},
        }),
      ).kind,
      SmartImportKind.character,
    );
    expect(
      detectSmartImport(
        jsonBytes({'prompts': [], 'entries': {}, 'findRegex': 'x'}),
      ).kind,
      SmartImportKind.preset,
    );
    expect(
      detectSmartImport(jsonBytes({'entries': {}, 'findRegex': 'x'})).kind,
      SmartImportKind.worldbook,
    );
    expect(
      detectSmartImport(
        _zip({
          'manifest.json': jsonBytes({}),
          'main.js': utf8.encode('export {};'),
          'card.json': cardDocument(),
        }),
      ).kind,
      SmartImportKind.character,
    );
  });

  test('专用格式只识别首行、根标记或目录，不读取其正文', () {
    final header = jsonBytes({
      'user_name': '用户',
      'character_name': '角色',
      'chat_metadata': {},
    });
    final chat = Uint8List.fromList([...header, 10, 0xff, 0xfe]);
    final plugin = _zip({
      'manifest.json': [0xff],
      'main.js': [0xff],
    });
    final model = Uint8List.fromList(
      utf8.encode(
        '{"providers":[{"format":"irrelevant"}],"format":"nyx-model-configuration",'
        '"providers": invalid body',
      ),
    );
    for (final (bytes, kind) in [
      (chat, SmartImportKind.chatHistory),
      (plugin, SmartImportKind.plugin),
      (model, SmartImportKind.modelConfiguration),
    ]) {
      expect(detectSmartImport(bytes).kind, kind);
      final preview = parseSmartImport(bytes, fileName: '内容.json');
      expect(preview.canImport, false);
      expect(preview.resources, isEmpty);
      expect(preview.characterDraft, isNull);
    }
  });

  test('JSONL 首行必须有三项特征，只有聊天消息不冒充聊天包', () {
    expect(
      detectSmartImport(jsonBytes({'mes': '消息', 'is_user': true})).kind,
      SmartImportKind.unknown,
    );
    expect(
      detectSmartImport(
        jsonBytes({
          'user_name': '用户',
          'character_name': '角色',
          'chat_metadata': [],
        }),
      ).kind,
      SmartImportKind.unknown,
    );
    expect(
      () => detectSmartImport(Uint8List.fromList(utf8.encode('{}\n{}'))),
      throwsA(isA<SmartImportException>()),
    );
    final header = jsonBytes({
      'user_name': '用户',
      'character_name': '角色',
      'chat_metadata': {},
    });
    expect(
      detectSmartImport(
        Uint8List.fromList([0xef, 0xbb, 0xbf, ...header, 10, 0xff]),
      ).kind,
      SmartImportKind.chatHistory,
    );
    expect(
      () => detectSmartImport(
        Uint8List.fromList([
          ..._pad(header, ChatJsonlCodec.maxLineBytes + 1),
          10,
          0xff,
        ]),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
  });

  test('PNG 无资料、普通 ZIP 和空 ZIP 分别报告原因', () {
    expect(
      detectSmartImport(testPng()).unknownReason,
      SmartImportUnknownReason.pngWithoutCard,
    );
    for (final bytes in [
      _zip({
        'readme.txt': [1],
      }),
      _zip({'manifest.json': jsonBytes({})}),
      _zip({}),
    ]) {
      expect(
        detectSmartImport(bytes).unknownReason,
        SmartImportUnknownReason.unrelatedZip,
      );
    }
  });

  test('空文件、BOM、漂亮打印与嵌套 format', () {
    expect(detectSmartImport(Uint8List(0)).kind, SmartImportKind.unknown);
    expect(
      detectSmartImport(
        Uint8List.fromList([0xef, 0xbb, 0xbf, ...cardDocument()]),
      ).kind,
      SmartImportKind.character,
    );
    final pretty = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert({
          'prompts': [],
          'extensions': {'format': 'nyx-model-configuration'},
        }),
      ),
    );
    expect(detectSmartImport(pretty).kind, SmartImportKind.preset);
    expect(
      detectSmartImport(jsonBytes({'format': {}, 'prompts': []})).kind,
      SmartImportKind.unknown,
    );
    expect(
      detectSmartImport(jsonBytes({'format': 1, 'prompts': []})).kind,
      SmartImportKind.unknown,
    );
  });

  test('仅根对象键可声明格式，转义键有效且截断标记不降级猜测', () {
    expect(
      detectSmartImport(jsonBytes([null, 'format', 'nyx-model-configuration']))
          .kind,
      SmartImportKind.unknown,
    );
    expect(
      detectSmartImport(
        jsonBytes([
          {'findRegex': 'x'},
          'format',
          QuickPhraseCodec.format,
        ]),
      ).kind,
      SmartImportKind.regex,
    );
    expect(
      detectSmartImport(
        Uint8List.fromList(
          utf8.encode(
            r'{"\u0066ormat":"nyx-model-configuration","body": invalid',
          ),
        ),
      ).kind,
      SmartImportKind.modelConfiguration,
    );
    expect(
      detectSmartImport(
        Uint8List.fromList(utf8.encode('{"prompts":[],"format":"nyx-model-')),
      ).kind,
      SmartImportKind.unknown,
    );
  });

  test('截断 JSON、PNG 和 ZIP 拒绝，不把损坏容器当未知格式', () {
    expect(
      () => detectSmartImport(Uint8List.fromList(utf8.encode('{"x":'))),
      throwsA(isA<SmartImportException>()),
    );
    final png = cardPng();
    expect(
      () => detectSmartImport(Uint8List.sublistView(png, 0, png.length - 5)),
      throwsA(isA<CharacterImportException>()),
    );
    final zip = _zip({'card.json': cardDocument()});
    expect(
      () => detectSmartImport(Uint8List.sublistView(zip, 0, zip.length - 5)),
      throwsA(isA<SmartImportException>()),
    );
    expect(
      () => parseSmartImport(
        jsonBytes({'spec': 'chara_card_v3'}),
        fileName: '卡.json',
      ),
      throwsA(isA<CharacterImportException>()),
    );
  });

  test('按类别沿用文件字节上限，超过上限使用已有失败分类', () {
    expect(
      () => detectSmartImport(Uint8List(maxCardFileBytes + 1)),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(
        _pad(jsonBytes({'prompts': []}), ResourceImportFiles.maxFileBytes + 1),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(
        _pad(
          jsonBytes({'format': QuickPhraseCodec.format}),
          QuickPhraseCodec.maxBytes + 1,
        ),
      ),
      throwsA(
        isA<QuickPhraseExchangeException>().having(
          (e) => e.issue,
          'issue',
          QuickPhraseExchangeIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(
        _pad(
          jsonBytes({'format': ResourceBundleMapper.format}),
          ResourceBundleMapper.maxBytes + 1,
        ),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(
        _pad(jsonBytes({'format': 'nyx-model-configuration'}), 1024 * 1024 + 1),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(_pad(cardDocument(), maxCardDocumentBytes + 1)),
      throwsA(
        isA<CharacterImportException>().having(
          (e) => e.issue,
          'issue',
          CharacterImportIssue.fileTooLarge,
        ),
      ),
    );
    final header = jsonBytes({
      'user_name': '',
      'character_name': '',
      'chat_metadata': {},
    });
    expect(
      () => detectSmartImport(
        _pad(Uint8List.fromList([...header, 10]), ChatJsonlCodec.maxBytes + 1),
      ),
      throwsA(isA<SmartImportException>()),
    );
  });

  test('嵌套深度和 ZIP 目录数量有界，插件只用目录即可拒绝超大条目', () {
    final nested =
        '${List.filled(65, '[').join()}0${List.filled(65, ']').join()}';
    expect(
      () => detectSmartImport(Uint8List.fromList(utf8.encode(nested))),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      detectSmartImport(
        _zip({
          for (var i = 0; i < CharacterArchiveReader.maxEntries; i++)
            'asset$i.txt': [1],
        }),
      ).kind,
      SmartImportKind.unknown,
    );
    expect(
      () => detectSmartImport(
        _zip({
          for (var i = 0; i <= CharacterArchiveReader.maxEntries; i++)
            'asset$i.txt': [1],
        }),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    const pluginLimits = PluginPackageLimits();
    expect(
      detectSmartImport(
        _zip({
          'manifest.json': jsonBytes({}),
          'main.js': [1],
          for (var i = 2; i < pluginLimits.fileCount; i++) 'asset$i.txt': [1],
        }),
      ).kind,
      SmartImportKind.plugin,
    );
    expect(
      () => detectSmartImport(
        _zip({
          'manifest.json': jsonBytes({}),
          'main.js': [1],
          for (var i = 2; i <= pluginLimits.fileCount; i++) 'asset$i.txt': [1],
        }),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
    expect(
      () => detectSmartImport(
        _zip({
          'manifest.json': jsonBytes({}),
          'main.js': [1],
          'assets/large.txt': Uint8List(4 * 1024 * 1024 + 1),
        }),
      ),
      throwsA(
        isA<SmartImportException>().having(
          (e) => e.issue,
          'issue',
          SmartImportIssue.tooLarge,
        ),
      ),
    );
  });
}
