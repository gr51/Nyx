// 验证插件清单与有限 ZIP 导入对路径、权限、ABI、链接、重复和解压炸弹的拒绝。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/plugins/data/services/plugin_manifest_codec.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';

import '../../plugin_package_fixture.dart';

void main() {
  const validator = PluginArchiveValidator();
  final rejected = throwsA(isA<PluginPackageException>());
  group('strict manifest', () {
    test('接受宿主已实现的权限，模型集合不可变', () {
      final value = PluginManifestCodec.decode(
        utf8.encode(jsonEncode(pluginManifest())),
      );
      expect(value.capabilities, {PluginCapability.storageLocal});
      expect(
        PluginManifestCodec.decode(
          utf8.encode(
            jsonEncode(
              pluginManifest(
                capabilities: [
                  'ui.render',
                  'chat.read',
                  'storage.local',
                  'chat.generate',
                ],
              ),
            ),
          ),
        ).capabilities,
        PluginApi.supportedCapabilities,
      );
      expect(() => value.capabilities.clear(), throwsUnsupportedError);
      expect(() => value.assets.add('assets/no'), throwsUnsupportedError);
    });
    for (final permission in [
      'unknown',
      'network',
      'variables.read',
      'variables.write',
    ]) {
      test('拒绝未知或暂不支持权限 $permission', () {
        expect(
          () => validator.validate(
            pluginZip(manifest: pluginManifest(capabilities: [permission])),
          ),
          rejected,
        );
      });
    }
    for (final id in ['../x', 'X', '', 'a/b', 'C:root', 'a' * 65, 'a.b']) {
      test(
        '拒绝无效 ID $id',
        () => expect(
          () => validator.validate(pluginZip(manifest: pluginManifest(id: id))),
          rejected,
        ),
      );
    }
    test('拒绝未知字段、缺失字段、错误字段类型及 ABI', () {
      final manifests = [
        {
          ...pluginManifest(),
          'scripts': ['install.sh'],
        },
        {...pluginManifest()}..remove('name'),
        {...pluginManifest(), 'abiVersion': 3},
        {...pluginManifest(), 'abiVersion': 1.0},
        {...pluginManifest(), 'schemaVersion': 2},
        {...pluginManifest(), 'version': 'latest'},
        {...pluginManifest(), 'css': null},
        {
          ...pluginManifest(),
          'capabilities': ['storage.local', 'storage.local'],
        },
        {...pluginManifest(), 'name': 'bad\nname'},
      ];
      for (final value in manifests) {
        expect(() => validator.validate(pluginZip(manifest: value)), rejected);
      }
    });
    test('拒绝重复 JSON 键和过深清单', () {
      final text = jsonEncode(pluginManifest())
          .replaceFirst('{', '{"abiVersion":99,');
      expect(() => PluginManifestCodec.decode(utf8.encode(text)), rejected);
      expect(
        () =>
            PluginManifestCodec.decode(utf8.encode('${'[' * 40}0${']' * 40}')),
        rejected,
      );
    });
    test('ABI v2 接受扩展能力和贡献字段并可稳定往返', () {
      final raw = <String, Object?>{
        ...pluginManifest(),
        'abiVersion': PluginApi.abiVersionV2,
        'minAppVersion': '2.1.0',
        'capabilities': [
          'variables.read',
          'tables.read',
          'events.subscribe',
          'commands.register',
        ],
        'contributions': {
          'slots': ['composerToolbar'],
          'settingsSchema': [
            {'key': 'enabled', 'label': 'Enabled', 'type': 'toggle'},
          ],
        },
      };
      final decoded = PluginManifestCodec.decode(utf8.encode(jsonEncode(raw)));
      expect(decoded.abiVersion, PluginApi.abiVersionV2);
      expect(decoded.minAppVersion, '2.1.0');
      expect(decoded.capabilities.map((item) => item.id).toSet(), {
        'variables.read',
        'tables.read',
        'events.subscribe',
        'commands.register',
      });
      expect(decoded.contributions?['slots'], ['composerToolbar']);
      final encoded = PluginManifestCodec.encode(decoded);
      expect(
        PluginManifestCodec.encode(
          PluginManifestCodec.decode(utf8.encode(jsonEncode(encoded))),
        ),
        encoded,
      );
      expect(
        () => (decoded.contributions!['slots'] as List).add('pluginPage'),
        throwsUnsupportedError,
      );
    });
    test('ABI v2 可选最低应用版本仍须是有效 semver', () {
      expect(
        () => PluginManifestCodec.decode(
          utf8.encode(
            jsonEncode({
              ...pluginManifest(),
              'abiVersion': 2,
              'minAppVersion': 'latest',
            }),
          ),
        ),
        rejected,
      );
    });
    for (final entry in [
      '/root.js',
      '../main.mjs',
      'lib/../../x.js',
      'C:/x.js',
      r'lib\x.js',
      'https://x.js',
      'file.txt',
    ]) {
      test('拒绝不安全或非 ESM 入口 $entry', () {
        expect(
          () => validator.validate(
            pluginZip(manifest: {...pluginManifest(), 'entry': entry}),
          ),
          rejected,
        );
      });
    }
  });
  group('bounded ZIP', () {
    test('空目录和中央目录大小不符保持 size 失败分类', () {
      final empty = testZip([]);
      final invalidDirectory = pluginZip();
      final data = ByteData.sublistView(invalidDirectory);
      final sizeOffset = invalidDirectory.length - 22 + 12;
      data.setUint32(
        sizeOffset,
        data.getUint32(sizeOffset, Endian.little) + 1,
        Endian.little,
      );
      for (final bytes in [empty, invalidDirectory]) {
        expect(
          () => validator.validate(bytes),
          throwsA(
            isA<PluginPackageException>().having(
              (error) => error.code,
              'code',
              'size',
            ),
          ),
        );
      }
    });
    test('接受 ESM、声明的 CSS 与素材，不执行有副作用的源码', () {
      final bytes = pluginZip(
        manifest: pluginManifest(
          css: ['theme.css'],
          assets: ['assets/icon.bin'],
        ),
        extra: [
          ZipTestEntry('theme.css', utf8.encode(':root { color: red; }')),
          ZipTestEntry('assets/', [], mode: 0x4000),
          ZipTestEntry('assets/icon.bin', [1, 2, 3], method: 8),
          ZipTestEntry(
            'lib/helper.mjs',
            utf8.encode('export const n = 1;'),
            method: 8,
          ),
        ],
      );
      final package = validator.validate(bytes);
      expect(package.files.length, 5);
      expect(package.digest, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(() => package.files['main.mjs']![0] = 0, throwsUnsupportedError);
    });
    for (final path in [
      '../escape',
      '/absolute',
      r'lib\escape',
      'C:/escape',
      'a/./b',
      'a//b',
      'a/../b',
      'assets/a.',
      'assets/CON.png',
      'assets/%2e%2e',
      'assets/na\u0000me',
    ]) {
      test(
        '原始 ZIP 路径拒绝 $path',
        () => expect(
          () => validator.validate(
            pluginZip(
              extra: [
                ZipTestEntry(path, [1]),
              ],
            ),
          ),
          rejected,
        ),
      );
    }
    test('拒绝完全重复、大小写重复及文件目录冲突', () {
      for (final entries in [
        [
          ZipTestEntry('main.mjs', [1]),
        ],
        [
          ZipTestEntry('MAIN.MJS', [1]),
        ],
        [
          ZipTestEntry('assets', [1]),
          ZipTestEntry('assets/file', [1]),
        ],
        [
          ZipTestEntry('folder/', [], mode: 0x4000),
          ZipTestEntry('folder', [1]),
        ],
      ]) {
        expect(() => validator.validate(pluginZip(extra: entries)), rejected);
      }
    });
    test('拒绝符号链接、特殊文件和伪目录', () {
      for (final mode in [0xa000, 0x1000, 0x2000, 0x6000, 0x4000]) {
        expect(
          () => validator.validate(
            pluginZip(
              extra: [
                ZipTestEntry('assets/link', [1], mode: mode),
              ],
            ),
          ),
          rejected,
        );
      }
    });
    test('拒绝加密、未知压缩、本地路径不一致和截断', () {
      for (final entry in [
        ZipTestEntry('bad.mjs', [1], flags: 1),
        ZipTestEntry('bad.mjs', [1], method: 99),
        ZipTestEntry('bad.mjs', [1], localName: 'other.mjs'),
      ]) {
        expect(() => validator.validate(pluginZip(extra: [entry])), rejected);
      }
      final bytes = pluginZip();
      expect(
        () => validator.validate(bytes.sublist(0, bytes.length - 1)),
        rejected,
      );
      expect(() => validator.validate(Uint8List(30)), rejected);
    });
    test('拒绝 CRC 损坏及实际解压超过声明大小的炸弹', () {
      final bytes = pluginZip();
      bytes[30 + 'manifest.json'.length] ^= 1;
      expect(() => validator.validate(bytes), rejected);
      expect(
        () => validator.validate(
          pluginZip(
            extra: [
              ZipTestEntry(
                'bomb.mjs',
                List.filled(1000000, 65),
                method: 8,
                declaredSize: 1,
              ),
            ],
          ),
        ),
        throwsA(
          isA<PluginPackageException>().having(
            (error) => error.code,
            'code',
            'size',
          ),
        ),
      );
    });
    test('拒绝 JS/CSS 聚合、总解压大小、包大小和文件数超限', () {
      final cases = [
        (const PluginPackageLimits(jsBytes: 4), pluginZip()),
        (
          const PluginPackageLimits(cssBytes: 4),
          pluginZip(
            manifest: pluginManifest(css: ['x.css']),
            extra: [
              ZipTestEntry('x.css', [1, 2, 3, 4, 5]),
            ],
          ),
        ),
        (const PluginPackageLimits(totalBytes: 4), pluginZip()),
        (const PluginPackageLimits(fileBytes: 4), pluginZip()),
        (const PluginPackageLimits(archiveBytes: 4), pluginZip()),
        (const PluginPackageLimits(fileCount: 1), pluginZip()),
      ];
      for (final (limits, bytes) in cases) {
        expect(
          () => PluginArchiveValidator(limits: limits).validate(bytes),
          rejected,
        );
      }
    });
    test('拒绝 ZIP64 标记、多卷和目录外隐藏条目', () {
      final bytes = pluginZip();
      final data = ByteData.sublistView(bytes);
      data.setUint16(bytes.length - 22 + 4, 1, Endian.little);
      expect(() => validator.validate(bytes), rejected);
      final zip64 = pluginZip();
      final zip64Data = ByteData.sublistView(zip64);
      final central = zip64Data.getUint32(
        zip64.length - 22 + 16,
        Endian.little,
      );
      zip64Data.setUint32(central + 24, 0xffffffff, Endian.little);
      expect(() => validator.validate(zip64), rejected);
      expect(() => validator.validate([0, ...pluginZip()]), rejected);
    });
    test('拒绝缺少清单、入口和声明的素材及非插件文件', () {
      expect(
        () => validator.validate(
          testZip([
            ZipTestEntry('main.mjs', [1]),
          ]),
        ),
        rejected,
      );
      expect(
        () => validator.validate(pluginZip(includeEntry: false)),
        rejected,
      );
      expect(
        () => validator.validate(
          pluginZip(manifest: pluginManifest(assets: ['assets/no.png'])),
        ),
        rejected,
      );
      expect(
        () => validator.validate(
          pluginZip(
            extra: [
              ZipTestEntry('install.sh', [1]),
            ],
          ),
        ),
        rejected,
      );
      expect(
        () => validator.validate(
          pluginZip(
            extra: [
              ZipTestEntry('assets/undeclared', [1]),
            ],
          ),
        ),
        rejected,
      );
    });
  });
}
