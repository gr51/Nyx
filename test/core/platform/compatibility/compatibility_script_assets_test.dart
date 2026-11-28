// 验证审核脚本清单的固定摘要、精确地址、容量以及静态通道隔离。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_offline_catalog.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_assets.dart';

const _payload = 'globalThis.nyxOfflineFixture = 7;\n';
const _hash =
    '92547ff2e8faa79e6ed0032137585ee1f7cfb92f559e725399327a109b5cab4a';
const _alias = 'https://cdn.example/pkg@1.0.0/fixture.js';
const _url = '$compatibilityScriptAssetOrigin/assets/nyx/fixture-v1.js';

CompatibilityScriptAsset _entry({
  String name = 'nyx/fixture-v1.js',
  String mime = compatibilityScriptAssetMime,
  String version = '1.0.0',
  String licenseId = 'LicenseRef-Nyx-Fixture',
  String hash = _hash,
  Uint8List? bytes,
  List<String> aliases = const [_alias],
}) => CompatibilityScriptAsset.reviewed(
  name: name,
  mime: mime,
  version: version,
  licenseId: licenseId,
  sha256Hex: hash,
  bytes: bytes ?? Uint8List.fromList(utf8.encode(_payload)),
  aliases: aliases,
);

final _invalidInput = isA<CompatibilityException>().having(
  (error) => error.issue,
  'issue',
  CompatibilityIssue.invalidInput,
);
final _tooLarge = isA<CompatibilityException>().having(
  (error) => error.issue,
  'issue',
  CompatibilityIssue.inputTooLarge,
);

void main() {
  test(
    'reviewed registration snapshots bytes and crosses only script start',
    () {
      final source = Uint8List.fromList(utf8.encode(_payload));
      final aliases = [_alias];
      final entry = _entry(bytes: source, aliases: aliases);
      final reviewedEntries = [entry];
      final assets = compatibilityOfflineAssets(
        reviewedScripts: CompatibilityScriptManifest.reviewed(reviewedEntries),
      );
      source[0] = 0;
      aliases.clear();
      reviewedEntries.clear();
      expect(entry.url, _url);
      expect(entry.aliases, [_alias]);
      expect(assets.resolve(_url), isNull);
      expect(assets.resolve(_alias), isNull);
      expect(assets.resolveScript(_url), isNull);
      expect(assets.resolveScript(_alias), isNull);
      expect(assets.resolveScript(_url, scriptsEnabled: true), same(entry));
      expect(assets.resolveScript(_alias, scriptsEnabled: true), same(entry));
      expect(
        assets.toStartArguments(scriptsEnabled: false).keys,
        unorderedEquals(['files', 'aliases']),
      );
      final start = assets.toStartArguments(scriptsEnabled: true);
      expect((start['files'] as Map).keys, ['nyx/document-v1.css']);
      expect(start['aliases'], isEmpty);
      expect(start['scriptAssets'], [
        {
          'name': 'nyx/fixture-v1.js',
          'mime': 'text/javascript',
          'version': '1.0.0',
          'licenseId': 'LicenseRef-Nyx-Fixture',
          'sha256': _hash,
          'bytes': utf8.encode(_payload),
          'aliases': [_alias],
        },
      ]);
      expect(() => entry.bytes[0] = 0, throwsUnsupportedError);
      expect(entry.toString(), isNot(contains('fixture')));
    },
  );

  test('aliases and scripts resolve exact paths without normalizing input', () {
    final assets = CompatibilityAssets(
      scriptManifest: CompatibilityScriptManifest.reviewed([_entry()]),
    );
    for (final url in [
      '$_url/',
      '$_url?other=1',
      '$_url#fr',
      '$_alias.map',
      '$_alias/',
      '$_alias?other=1',
      'https://CDN.example/pkg@1.0.0/fixture.js',
      'https://cdn.example/pkg@1.0.0/other.js',
      'https://cdn.example/pkg@1.0.0/%66ixture.js',
      'https://cdn.example/pkg@1.0.0/../pkg@1.0.0/fixture.js',
      'https://cdn.example.evil.example/pkg@1.0.0/fixture.js',
      'file:///fixture.js',
    ]) {
      expect(
        assets.resolveScript(url, scriptsEnabled: true),
        isNull,
        reason: url,
      );
    }
    for (final badAlias in [
      'https://*.example/fixture.js',
      'https://cdn.example/',
      'https://cdn.example/folder/',
      'https://cdn.example//fixture.js',
      'https://cdn.example/folder/../fixture.js',
      'https://cdn.example/%2e%2e/fixture.js',
      'https://cdn.example/fixture.js?x=1',
      'https://cdn.example/fixture.js#x',
      'https://cdn.example:443/fixture.js',
      'https://user@cdn.example/fixture.js',
      'https://CDN.example/fixture.js',
      '$_alias\n',
      _url,
      '$compatibilityAssetOrigin/assets/fixture.js',
      'http://cdn.example/fixture.js',
      'file:///fixture.js',
    ]) {
      expect(
        () => _entry(aliases: [badAlias]),
        throwsA(_invalidInput),
        reason: badAlias,
      );
    }
  });

  test(
    'invalid review metadata, modified bytes and ambiguous entries fail closed',
    () {
      for (final name in [
        '../fixture.js',
        'a/../fixture.js',
        '.js',
        'fixture.css',
      ]) {
        expect(() => _entry(name: name), throwsA(_invalidInput));
      }
      expect(() => _entry(mime: 'text/css'), throwsA(_invalidInput));
      expect(() => _entry(version: ''), throwsA(_invalidInput));
      expect(
        () => _entry(licenseId: 'not a license identifier'),
        throwsA(_invalidInput),
      );
      expect(() => _entry(hash: _hash.toUpperCase()), throwsA(_invalidInput));
      expect(
        () => _entry(bytes: Uint8List.fromList(utf8.encode('$_payload '))),
        throwsA(_invalidInput),
      );
      expect(() => _entry(aliases: [_alias, _alias]), throwsA(_invalidInput));
      expect(
        () => CompatibilityScriptManifest.reviewed([
          _entry(aliases: []),
          _entry(aliases: []),
        ]),
        throwsA(_invalidInput),
      );
      expect(
        () => CompatibilityScriptManifest.reviewed([
          _entry(),
          _entry(name: 'another.js'),
        ]),
        throwsA(_invalidInput),
      );
      expect(
        () => CompatibilityAssets(
          files: {'cover.png': Uint8List(1)},
          aliases: {_alias: 'cover.png'},
          scriptManifest: CompatibilityScriptManifest.reviewed([_entry()]),
        ),
        throwsA(_invalidInput),
      );
      expect(
        () => CompatibilityAssets(
          files: {'cover.png': Uint8List(1)},
          aliases: {_url: 'cover.png'},
        ),
        throwsA(_invalidInput),
      );
    },
  );

  test('size and count limits apply before transport', () {
    expect(
      () => _entry(bytes: Uint8List(compatibilityMaxScriptAssetBytes + 1)),
      throwsA(_tooLarge),
    );
    expect(
      () => CompatibilityScriptManifest.reviewed(
        List.filled(compatibilityMaxScriptAssets + 1, _entry()),
      ),
      throwsA(_tooLarge),
    );
    expect(
      () => CompatibilityScriptManifest.reviewed([
        _entry(aliases: List.generate(32, (i) => 'https://cdn.example/$i.js')),
        _entry(name: 'next.js', aliases: [_alias]),
      ]),
      throwsA(_tooLarge),
    );
    final bytes = Uint8List(compatibilityMaxScriptAssetBytes);
    final hash = sha256.convert(bytes).toString();
    final large = List.generate(
      5,
      (i) => _entry(name: '$i.js', aliases: [], bytes: bytes, hash: hash),
    );
    expect(
      () => CompatibilityScriptManifest.reviewed(large),
      throwsA(_tooLarge),
    );
    expect(
      () => CompatibilityAssets(
        files: {for (var i = 0; i < 8; i++) '$i.png': bytes},
        scriptManifest: CompatibilityScriptManifest.reviewed([_entry()]),
      ),
      throwsA(_tooLarge),
    );
  });

  test('character files cannot register scripts; default catalog has none', () {
    final assets = compatibilityOfflineAssets();
    expect(
      assets.toStartArguments(scriptsEnabled: true),
      isNot(contains('scriptAssets')),
    );
    expect(assets.resolveScript(_alias, scriptsEnabled: true), isNull);
    expect(
      () => compatibilityOfflineAssets(
        characterResources: {'fixture.js': Uint8List(1)},
      ),
      throwsA(_invalidInput),
    );
  });

  test('reserved script origin cannot be imported as a media alias', () {
    for (final url in [
      _url,
      'https://NYX-COMPAT-SCRIPTS.INVALID/assets/nyx/fixture-v1.js',
      '$compatibilityAssetOrigin/assets/cover.png',
    ]) {
      expect(
        () => CompatibilityAssets(
          files: {'cover.png': Uint8List(1)},
          aliases: {url: 'cover.png'},
        ),
        throwsA(_invalidInput),
      );
    }
  });
}
