// 验证内存静态资产、别名的有界校验与外部地址默认拒绝。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';

void main() {
  test('resolves only exact virtual asset paths and registered aliases', () {
    final assets = CompatibilityAssets(
      files: {'images/cover.png': Uint8List.fromList([1, 2, 3])},
      aliases: {'https://cdn.example/assets/cover.png': 'images/cover.png'},
    );
    expect(assets.resolve('$compatibilityAssetOrigin/assets/images/cover.png'),
        'images/cover.png');
    expect(assets.resolve('https://cdn.example/assets/cover.png'), 'images/cover.png');
    for (final url in [
      'https://cdn.example/missing.png',
      'https://cdn.example/assets/cover.png?token=x',
      'https://cdn.example/assets/../cover.png',
      'file:///data/secret.png',
      'http://cdn.example/assets/cover.png',
      'javascript:alert(1)',
      '$compatibilityAssetOrigin/assets/%2e%2e/cover.png',
    ]) {
      expect(assets.resolve(url), isNull, reason: 'denied $url');
    }
  });

  test('copies bytes and rejects script, traversal, unreviewed and oversized assets', () {
    final source = Uint8List.fromList([4, 5]);
    final assets = CompatibilityAssets(files: {'image.webp': source});
    source[0] = 9;
    expect(assets.files['image.webp']![0], 4);
    for (final path in ['../image.png', 'sub/../../image.png', 'code.js', 'page.html']) {
      expect(() => CompatibilityAssets(files: {path: Uint8List(0)}),
          throwsA(isA<CompatibilityException>()));
    }
    expect(
      () => CompatibilityAssets(files: {
        'large.png': Uint8List(compatibilityMaxAssetBytes + 1),
      }),
      throwsA(isA<CompatibilityException>().having(
        (error) => error.issue, 'issue', CompatibilityIssue.inputTooLarge,
      )),
    );
    expect(assets.toString(), isNot(contains('image.webp')));
  });

  test('aliases cannot expand to a filesystem, credentials or unregistered data', () {
    for (final url in [
      'file:///asset.png',
      'https://user:secret@cdn.example/image.png',
      'https://cdn.example:443/image.png',
      'https://cdn.example/%2e%2e/image.png',
      'https://cdn.example/a/../image.png',
      'https://cdn.example/image.png?key=secret',
    ]) {
      expect(
        () => CompatibilityAssets(
          files: {'image.png': Uint8List(0)},
          aliases: {url: 'image.png'},
        ),
        throwsA(isA<CompatibilityException>()),
      );
    }
    expect(
      () => CompatibilityAssets(aliases: {
        'https://cdn.example/image.png': 'missing.png',
      }),
      throwsA(isA<CompatibilityException>()),
    );
  });
}
