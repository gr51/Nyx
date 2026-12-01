// 验证重度 V3 卡片的 PNG/CHARX 往返，以及离线图像和字体的安全边界。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/charx_character_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_package_encoder.dart';
import 'package:nyx/features/library/data/services/character_offline_assets.dart';
import 'package:nyx/features/library/data/services/character_offline_font.dart';
import 'package:nyx/features/library/data/services/character_offline_image.dart';
import 'package:nyx/features/library/data/services/character_archive_reader.dart';
import 'package:nyx/features/library/data/services/png_character_metadata.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';

import '../../support/character_card_fixture.dart';

const _archiveDirectory = r'E:\Project\yetan-learning-archive\角色卡 及 正则 插件 世界书';

Map<String, Object?> _heavyCard() => {
  'spec': 'chara_card_v3',
  'spec_version': '3.0',
  'data': {
    ...cardFields(name: '重度 V3 往返'),
    'alternate_greetings': ['开场一', '', '开场三'],
    'character_book': {
      'name': '大型世界书',
      'entries': [
        for (var index = 0; index < 205; index++)
          {
            'uid': index,
            'keys': ['关键词 $index'],
            'content': '世界书正文 $index ${'内容' * 800}',
            'enabled': true,
          },
      ],
    },
    'assets': [
      {
        'type': 'background',
        'uri': 'embeded://assets/image/backdrop.png',
        'name': 'backdrop',
        'ext': 'png',
      },
    ],
    'extensions': {
      'tavern_helper': {'script': 'T' * (1024 * 1024)},
      'xiaobaix-tasks': {
        'tasks': ['task-a', 'task-b'],
      },
      'rvr_update': {
        'authorField': {'kept': true},
      },
      'depth_prompt': {'prompt': '深度提示', 'depth': 4, 'role': 'system'},
      'regex_scripts': [
        {
          'findRegex': '/old\\s+text/giu',
          'replaceString': '{{char}}的新文本',
          'placement': [1, 2],
          'disabled': false,
        },
      ],
    },
  },
};

Uint8List _pngWithCardChunks(List<(String, Uint8List)> cards) => testPng(
  chunks: [
    for (final (keyword, document) in cards)
      ('tEXt', cardText(document, keyword: keyword)),
  ],
);

Uint8List _woff({int fileSize = 65, int tableOffset = 64}) {
  final bytes = Uint8List(fileSize);
  final data = ByteData.sublistView(bytes)
    ..setUint32(0, 0x774f4646)
    ..setUint32(4, 0x00010000)
    ..setUint32(8, fileSize)
    ..setUint16(12, 1)
    ..setUint32(16, 28)
    ..setUint32(44 + 4, tableOffset)
    ..setUint32(44 + 8, 1)
    ..setUint32(44 + 12, 4);
  data.setUint32(44, 0x68656164);
  return bytes;
}

// 48 字节头后接一项表目录（head 标签索引 1、原长 4），压缩流紧随其后。
Uint8List _woff2({int fileSize = 51, int compressedSize = 1}) {
  final bytes = Uint8List(fileSize);
  ByteData.sublistView(bytes)
    ..setUint32(0, 0x774f4632)
    ..setUint32(4, 0x00010000)
    ..setUint32(8, fileSize)
    ..setUint16(12, 1)
    ..setUint32(16, 28)
    ..setUint32(20, compressedSize);
  bytes[48] = 0x01;
  bytes[49] = 0x04;
  return bytes;
}

void _expectPreservedCardContent(Object? value) {
  final expected = _heavyCard();
  final actual = value as Map<String, dynamic>;
  final expectedData = expected['data'] as Map<String, Object?>;
  final actualData = actual['data'] as Map<String, dynamic>;
  expect(actual['spec'], 'chara_card_v3');
  expect(
    actualData['alternate_greetings'],
    expectedData['alternate_greetings'],
  );
  expect(actualData['character_book'], expectedData['character_book']);
  expect(actualData['extensions'], expectedData['extensions']);
}

void _expectAuthorFieldsPreserved(
  Object? before,
  Object? after, {
  String? reason,
}) {
  final original = before as Map<String, dynamic>;
  final rewritten = after as Map<String, dynamic>;
  final originalData = original['data'] is Map<String, dynamic>
      ? original['data'] as Map<String, dynamic>
      : original;
  final rewrittenData = rewritten['data'] as Map<String, dynamic>;
  for (final key in const [
    'name',
    'description',
    'personality',
    'scenario',
    'first_mes',
    'mes_example',
    'character_book',
    'alternate_greetings',
    'group_only_greetings',
  ]) {
    if (originalData.containsKey(key)) {
      expect(
        rewrittenData[key],
        originalData[key],
        reason: reason == null ? key : '$reason: $key',
      );
    }
  }
  final originalExtensions = originalData['extensions'];
  final rewrittenExtensions = rewrittenData['extensions'];
  if (originalExtensions is Map<String, dynamic> &&
      rewrittenExtensions is Map<String, dynamic>) {
    for (final key in const [
      'tavern_helper',
      'xiaobaix-tasks',
      'rvr_update',
      'regex_scripts',
      'depth_prompt',
    ]) {
      if (originalExtensions.containsKey(key)) {
        expect(
          rewrittenExtensions[key],
          originalExtensions[key],
          reason: reason == null ? key : '$reason: $key',
        );
      }
    }
  }
}

Uint8List _zipWithMissingAsset(Uint8List document) {
  final archive = Archive()
    ..addFile(ArchiveFile('card.json', document.length, document));
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  final pngCard = _heavyCard();
  (pngCard['data'] as Map<String, Object?>).remove('assets');
  final pngSource = jsonBytes(pngCard);
  final v2 = jsonBytes({
    'spec': 'chara_card_v2',
    'spec_version': '2.0',
    'data': cardFields(name: '旧版 chunk'),
  });

  test(
    'reads ccv3-only PNG metadata and rewrites one intact V3 chunk',
    () async {
      final original = _pngWithCardChunks([('ccv3', pngSource)]);
      final draft = decodeCharacterFile(original);
      expect(draft.card.format.name, 'v3');
      expect(utf8.decode(draft.sourceDocument), utf8.decode(pngSource));

      final exported = await encodeCharacterCardPackageExport(
        draft.card,
        sourceDocument: draft.sourceDocument,
        portraitBytes: original,
        format: CharacterExportFormat.png,
      );
      final metadata = inspectCharacterPng(exported.bytes)!;
      _expectPreservedCardContent(
        jsonDecode(utf8.decode(base64Decode(utf8.decode(metadata)))),
      );
      expect(decodeCharacterFile(exported.bytes).card.format.name, 'v3');
    },
  );

  test('prefers ccv3 over legacy chara when both chunks are present', () async {
    final original = _pngWithCardChunks([('chara', v2), ('ccv3', pngSource)]);
    final draft = decodeCharacterFile(original);
    expect(draft.card.name, '重度 V3 往返');
    final exported = await encodeCharacterCardPackageExport(
      draft.card,
      sourceDocument: draft.sourceDocument,
      portraitBytes: original,
      format: CharacterExportFormat.png,
    );
    _expectPreservedCardContent(
      jsonDecode(
        utf8.decode(
          base64Decode(utf8.decode(inspectCharacterPng(exported.bytes)!)),
        ),
      ),
    );
  });

  test(
    'round-trips large V3 fields and declared offline media through CHARX',
    () async {
      final document = jsonBytes(_heavyCard());
      final draft = decodeCharacterFile(document);
      final backdrop = testPng();
      final exported = await encodeCharacterCardPackageExport(
        draft.card,
        sourceDocument: draft.sourceDocument,
        portraitBytes: null,
        format: CharacterExportFormat.charx,
        offlineAssets: {'assets/image/backdrop.png': backdrop},
      );
      final archive = CharacterArchiveReader(exported.bytes);
      final restored = jsonDecode(utf8.decode(archive.readFile('card.json')!));
      _expectPreservedCardContent(restored);
      expect(archive.readFile('assets/image/backdrop.png'), backdrop);
      final decoded = decodeCharacterFile(archive.readFile('card.json')!);
      expect(decoded.card.alternateGreetings, ['开场一', '', '开场三']);
      final restoredData = (restored as Map)['data'] as Map;
      expect(restoredData['character_book']['entries'], hasLength(205));
      expect(
        restoredData['extensions']['tavern_helper']['script'],
        'T' * (1024 * 1024),
      );
    },
  );

  test('offline asset paths and content are bounded and format checked', () {
    final image = testPng();
    expect(isCharacterOfflineAssetPath('assets/image/backdrop.png'), isTrue);
    expect(isCharacterOfflineAssetPath('../escape.png'), isFalse);
    expect(isCharacterOfflineAssetPath('assets/../../escape.png'), isFalse);
    expect(isCharacterOfflineAssetPath('assets/image/portrait.png.'), isFalse);
    expect(
      declaredCharacterOfflinePaths([
        {'uri': 'embeded://assets/image/backdrop.png'},
        {'uri': './assets/image/second.webp'},
        {'uri': 'https://example.invalid/remote.png'},
      ]),
      ['assets/image/backdrop.png', 'assets/image/second.webp'],
    );
    expect(isStaticCharacterOfflineImage('cover.jpg', image), isFalse);
    expect(isStaticCharacterOfflineImage('cover.png', image), isTrue);
    expect(
      isStaticCharacterOfflineImage('large.png', testPng(width: 5000)),
      isFalse,
    );

    expect(isCharacterOfflineFont('woff', _woff()), isTrue);
    expect(isCharacterOfflineFont('woff2', _woff2()), isTrue);
    expect(isCharacterOfflineFont('woff2', _woff2(compressedSize: 2)), isFalse);
    expect(isCharacterOfflineFont('woff', _woff(tableOffset: 63)), isFalse);
    expect(isCharacterOfflineFont('woff', _woff(tableOffset: 65)), isFalse);

    final selection = CharacterOfflineAssetSelection();
    expect(selection.add('assets/image/cover.png', image), isTrue);
    expect(selection.add('assets/image/COVER.PNG', image), isFalse);
    expect(selection.add('../escape.png', image), isFalse);
    expect(
      selection.add(
        'assets/font/large.woff',
        Uint8List(CharacterOfflineAssetSelection.maxEntryBytes + 1),
      ),
      isFalse,
    );
  });

  test(
    'a missing optional decorative file does not block CHARX card import',
    () {
      final document = jsonBytes({
        'spec': 'chara_card_v3',
        'spec_version': '3.0',
        'data': {
          ...cardFields(name: '缺少装饰图'),
          'assets': [
            {
              'type': 'background',
              'uri': 'embeded://assets/image/missing.png',
              'ext': 'png',
            },
          ],
        },
      });
      final draft = decodeCharacterArchive(_zipWithMissingAsset(document));
      expect(draft.card.name, '缺少装饰图');
      expect(draft.offlineAssets, isEmpty);
    },
  );

  final archiveDirectory = Directory(_archiveDirectory);
  final sampleFiles = archiveDirectory.existsSync()
      ? archiveDirectory
            .listSync(followLinks: false)
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.png'))
            .take(4)
            .toList()
      : <File>[];
  test('inspects and re-encodes four read-only archive PNG samples', () async {
    for (final file in sampleFiles) {
      final original = await file.readAsBytes();
      final metadata = inspectCharacterPng(original);
      expect(metadata, isNotNull, reason: file.uri.pathSegments.last);
      final draft = decodeCharacterFile(original);
      final repackaged = rewriteCharacterPngForExport(
        original,
        maxBytes: 16 * 1024 * 1024,
        document: draft.sourceDocument,
        useV3Keyword: draft.card.format == CharacterCardFormat.v3,
      );
      final rewrittenMetadata = inspectCharacterPng(repackaged);
      expect(rewrittenMetadata, isNotNull);
      final rewritten = decodeCharacterFile(repackaged);
      expect(
        utf8.decode(base64Decode(utf8.decode(rewrittenMetadata!))),
        utf8.decode(draft.sourceDocument),
        reason: file.uri.pathSegments.last,
      );
      _expectAuthorFieldsPreserved(
        jsonDecode(utf8.decode(draft.sourceDocument)),
        jsonDecode(utf8.decode(rewritten.sourceDocument)),
        reason: file.uri.pathSegments.last,
      );
    }
  }, skip: sampleFiles.length < 4);
}
