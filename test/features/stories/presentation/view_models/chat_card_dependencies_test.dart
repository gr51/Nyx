// 验证卡片依赖汇总只读、脱敏、总预算及脚本清单故障隔离，不执行后台脚本。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_card_dependencies.dart';

const _card = CharacterCard(
  id: 'local-card',
  name: 'Private name',
  description: 'Private description',
  tags: [],
  openingMessage: '',
);
const _imported = CharacterCard(
  id: 'local-card',
  name: 'Private name',
  description: '',
  tags: [],
  openingMessage: '',
  source: TestCharacterSource.imported,
  hasEmbeddedScripts: true,
);

String _html(String content) =>
    '<html><head></head><body>$content</body></html>';
CompatibilityProjection _projection(List<String> bodies) =>
    CompatibilityProjection(
      messages: [
        for (var i = 0; i < bodies.length; i++)
          CompatibilityMessage(
            id: 'm$i',
            text: _html(bodies[i]),
            messageIndex: i,
          ),
      ],
      renderDepth: 16,
    );

Map<String, Object?> _script(
  String id, {
  String content = '/* inert */',
  bool enabled = true,
}) => {
  'type': 'script',
  'id': id,
  'name': 'private-script-name',
  'enabled': enabled,
  'content': content,
};

Map<String, Object?> _publicData(List<Object?> scripts) => {
  'extensions': {
    'tavern_helper': {'scripts': scripts},
  },
};

final class _PublicRepository
    implements CharacterRepository, CharacterPublicDataRepository {
  _PublicRepository(this.data, {this.failRead = false});
  final Map<String, Object?>? data;
  final bool failRead;
  var reads = 0;
  String? requestedId;

  @override
  Future<Map<String, Object?>?> loadPublicData(String characterId) async {
    reads++;
    requestedId = characterId;
    if (failRead) throw StateError('secret-repository-path');
    return data;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected repository call');
}

void main() {
  test('aggregates registered, missing, blocked and rejected without guessing base', () async {
    final assets = CompatibilityAssets(
      files: {'style.css': Uint8List.fromList(utf8.encode('body{}'))},
    );
    final report = await inspectChatCardDependencies(
      projection: _projection([
        '<link rel="stylesheet" href="$compatibilityAssetOrigin/assets/style.css">'
            '<link rel="stylesheet" href="./style.css">'
            '<link rel="stylesheet" href="$compatibilityAssetOrigin/assets/missing.css">',
        '<script src="https://remote.example/private-library.js"></script>'
            '<script src="file:///secret/code.js"></script>',
      ]),
      assets: assets,
      character: _card,
    );
    expect(report.frameCount, 2);
    expect(report.scannedFrameCount, 2);
    expect(report.registeredCount, 1);
    expect(report.missingCount, 2);
    expect(report.blockedCount, 1);
    expect(report.rejectedCount, 1);
    expect(report.relativeBaseRequiredCount, 1);
    expect(report.dependencyCount, 5);
    expect(report.hasUnavailableDependencies, isTrue);
    expect(report.incomplete, isFalse);
    expect(
      report.scriptInventoryStatus,
      ChatCardScriptInventoryStatus.notApplicable,
    );
    expect(
      report.notices,
      contains(ChatCardDependencyNotice.staticInspectionOnly),
    );
    expect(
      report.notices,
      contains(ChatCardDependencyNotice.relativeBaseRequired),
    );
  });

  test(
    'reads script metadata once and effective enabled honors folder state',
    () async {
      final repository = _PublicRepository(
        _publicData([
          _script('a', content: "import './relative.js';"),
          {
            'type': 'folder',
            'id': 'folder',
            'name': 'private-folder',
            'enabled': false,
            'scripts': [
              _script('b', content: "import 'https://remote.example/b.js';"),
            ],
          },
          _script('c', enabled: false),
        ]),
      );
      final before = jsonEncode(repository.data);
      final report = await inspectChatCardDependencies(
        projection: _projection(['<p>ok</p>']),
        assets: CompatibilityAssets(),
        character: _imported,
        repository: repository,
      );
      expect(repository.reads, 1);
      expect(repository.requestedId, _imported.id);
      expect(report.backgroundScriptCount, 3);
      expect(report.enabledScriptCount, 1);
      expect(report.scannedBackgroundScriptCount, 3);
      expect(report.missingCount, 1);
      expect(report.blockedCount, 1);
      expect(report.incomplete, isFalse);
      expect(report.scriptInventoryStatus, ChatCardScriptInventoryStatus.read);
      expect(
        report.notices,
        contains(ChatCardDependencyNotice.backgroundScriptsNotExecuted),
      );
      expect(jsonEncode(repository.data), before);
    },
  );

  test('opaque script source/code/dependencies metadata never becomes executable dependencies', () async {
    final report = await inspectChatCardDependencies(
      projection: _projection([]),
      assets: CompatibilityAssets(),
      character: _imported,
      repository: _PublicRepository(
        _publicData([
          {
            ..._script('metadata'),
            'source': 'https://secret.invalid/source.js',
            'code': "import 'https://secret.invalid/code.js';",
            'dependencies': ['https://secret.invalid/dependency.js'],
          },
        ]),
      ),
    );
    expect(report.backgroundScriptCount, 1);
    expect(report.dependencyCount, 0);
    expect(report.incomplete, isFalse);
  });

  test(
    'read failure and missing public data do not fail HTML diagnostics',
    () async {
      for (final repository in <CharacterRepository?>[
        null,
        _PublicRepository(null),
        _PublicRepository(null, failRead: true),
      ]) {
        final report = await inspectChatCardDependencies(
          projection: _projection([
            '<script src="https://remote.example/a.js"></script>',
          ]),
          assets: CompatibilityAssets(),
          character: _imported,
          repository: repository,
        );
        expect(report.blockedCount, 1);
        expect(report.incomplete, isTrue);
        expect(
          report.scriptInventoryStatus,
          ChatCardScriptInventoryStatus.notAvailable,
        );
        expect(report.backgroundScriptCount, 0);
      }
    },
  );

  test(
    'present malformed inventory and explicit null extensions stay diagnostic',
    () async {
      for (final data in [
        <String, Object?>{'extensions': null},
        _publicData([_script('duplicate'), _script('duplicate')]),
        _publicData([
          _script('good'),
          {..._script('bad'), 'content': 42},
        ]),
      ]) {
        final report = await inspectChatCardDependencies(
          projection: _projection(['<p>still readable</p>']),
          assets: CompatibilityAssets(),
          character: _imported,
          repository: _PublicRepository(data),
        );
        expect(report.scannedFrameCount, 1);
        expect(
          report.scriptInventoryStatus,
          ChatCardScriptInventoryStatus.invalid,
        );
        expect(
          report.backgroundScriptCount,
          0,
          reason: 'invalid inventory is not a fabricated partial count',
        );
        expect(report.incomplete, isTrue);
      }
    },
  );

  test('oversized script stays counted but is not scanned; later small source still works', () async {
    final report = await inspectChatCardDependencies(
      projection: _projection([]),
      assets: CompatibilityAssets(),
      character: _imported,
      repository: _PublicRepository(
        _publicData([
          _script('large', content: '界' * 90000),
          _script('small', content: "import './small.js';"),
        ]),
      ),
    );
    expect(report.backgroundScriptCount, 2);
    expect(report.enabledScriptCount, 2);
    expect(report.scannedBackgroundScriptCount, 1);
    expect(report.missingCount, 1);
    expect(report.incomplete, isTrue);
    expect(report.scriptInventoryStatus, ChatCardScriptInventoryStatus.read);
    expect(report.notices, contains(ChatCardDependencyNotice.sourceLimit));
  });

  test(
    'inventory own size limit is redacted and isolated from rendering',
    () async {
      final report = await inspectChatCardDependencies(
        projection: _projection(['ok']),
        assets: CompatibilityAssets(),
        character: _imported,
        repository: _PublicRepository(
          _publicData([
            _script(
              'large',
              content: 'x' * (CharacterScriptInventory.maxStringBytes + 1),
            ),
          ]),
        ),
      );
      expect(report.scannedFrameCount, 1);
      expect(
        report.scriptInventoryStatus,
        ChatCardScriptInventoryStatus.limited,
      );
      expect(report.incomplete, isTrue);
      expect(
        report.notices,
        contains(ChatCardDependencyNotice.scriptInventoryLimit),
      );
    },
  );

  test('global source budget includes HTML and scripts', () async {
    final report = await inspectChatCardDependencies(
      projection: _projection(['ok']),
      assets: CompatibilityAssets(),
      character: _imported,
      repository: _PublicRepository(
        _publicData([
          for (var i = 0; i < chatCardDependencyMaxSources + 2; i++)
            _script('s$i'),
        ]),
      ),
    );
    expect(report.backgroundScriptCount, chatCardDependencyMaxSources + 2);
    expect(
      report.scannedFrameCount + report.scannedBackgroundScriptCount,
      chatCardDependencyMaxSources,
    );
    expect(report.incomplete, isTrue);
  });

  test(
    'global UTF-8 budget is shared across accepted HTML and script sources',
    () async {
      final report = await inspectChatCardDependencies(
        projection: _projection([
          for (var i = 0; i < 4; i++) 'x' * (210 * 1024),
        ]),
        assets: CompatibilityAssets(),
        character: _imported,
        repository: _PublicRepository(
          _publicData([
            for (var i = 0; i < 3; i++)
              _script('s$i', content: '/*${'x' * (100 * 1024)}*/'),
          ]),
        ),
      );
      expect(report.scannedFrameCount, 4);
      expect(report.scannedBackgroundScriptCount, 1);
      expect(report.backgroundScriptCount, 3);
      expect(report.incomplete, isTrue);
    },
  );

  test(
    'aggregate dependency budget bounds repeated declarations across frames',
    () async {
      final report = await inspectChatCardDependencies(
        projection: _projection([
          for (var i = 0; i < 5; i++)
            '<link rel="stylesheet" href="./repeat.css">' * 128,
        ]),
        assets: CompatibilityAssets(),
        character: _card,
      );
      expect(report.dependencyCount, chatCardDependencyMaxEntries);
      expect(report.relativeBaseRequiredCount, chatCardDependencyMaxEntries);
      expect(report.scannedFrameCount, 4);
      expect(report.incomplete, isTrue);
    },
  );

  test(
    'unsupported scan syntax is incomplete, not a runtime verdict',
    () async {
      final report = await inspectChatCardDependencies(
        projection: _projection(['<script>import(computedValue)</script>']),
        assets: CompatibilityAssets(),
        character: _card,
      );
      expect(report.incomplete, isTrue);
      expect(report.dependencyCount, 0);
      expect(
        report.notices,
        containsAll([
          ChatCardDependencyNotice.staticInspectionOnly,
          ChatCardDependencyNotice.incompleteScan,
        ]),
      );
    },
  );

  test('output is immutable, redacted and no HTTP client is opened', () async {
    final assets = CompatibilityAssets();
    final report = await HttpOverrides.runZoned(
      () => inspectChatCardDependencies(
        projection: _projection([
          '<script src="https://secret-host.invalid/private-file.js"></script>'
              '<script>globalThis.secretMarker = true;</script>',
        ]),
        assets: assets,
        character: _imported,
        repository: _PublicRepository(
          _publicData([
            _script('private-id', content: 'globalThis.secretMarker = true;'),
          ]),
        ),
      ),
      createHttpClient: (_) => throw StateError('must not use HTTP'),
    );
    final output =
        '${jsonEncode(report.toJson())} $report '
        '${report.notices.map((notice) => notice.label)}';
    for (final secret in [
      'secret-host',
      'private-file',
      'private-id',
      'private-script-name',
      'secretMarker',
      'Private name',
      'https://',
    ]) {
      expect(output, isNot(contains(secret)));
    }
    expect(() => report.notices.clear(), throwsUnsupportedError);
    expect(assets.files, isEmpty);
  });
}
