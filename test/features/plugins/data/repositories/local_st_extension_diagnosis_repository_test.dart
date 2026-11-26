// 覆盖本地 ST 诊断仓库的取消、摘要返回与不触碰插件注册表语义。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/repositories/local_st_extension_diagnosis_repository.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_limits.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_storage.dart';
import 'package:nyx/features/plugins/data/services/static_st_extension_diagnostics.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';

import '../../plugin_package_fixture.dart';

Uint8List _stExtensionZip({
  List<ZipTestEntry> extra = const [],
  String source = '''
    throw new Error('must never execute');
    document.querySelector('#chat');
    fetch('https://invalid.example/private');
  ''',
}) => testZip([
  ZipTestEntry(
    'manifest.json',
    utf8.encode(
      jsonEncode({
        'display_name': 'synthetic extension',
        'js': 'extension.js',
        'requires': ['vectors'],
        'optional': ['caption'],
        'dependencies': ['synthetic-dependency'],
        'minimum_client_version': '1.12.0',
      }),
    ),
  ),
  ZipTestEntry('extension.js', utf8.encode(source), method: 8),
  ...extra,
]);

Matcher _failure(String code) => throwsA(
  isA<PluginPackageException>().having((error) => error.code, 'code', code),
);

Future<Map<String, List<int>>> _files(Directory directory) async {
  final result = <String, List<int>>{};
  await for (final entry in directory.list(recursive: true, followLinks: false)) {
    if (entry is File) {
      result[entry.path] = await entry.readAsBytes();
    }
  }
  return result;
}

void main() {
  test('选择取消返回 null 且不会调用扫描器', () async {
    var scanCount = 0;
    final repository = LocalStExtensionDiagnosisRepository(
      picker: () async => null,
      diagnose: (_) async {
        scanCount++;
        return const StaticStExtensionDiagnostics().diagnose(_stExtensionZip());
      },
    );

    expect(await repository.pickAndDiagnose(), isNull);
    expect(scanCount, 0);
  });

  test('默认后台扫描返回完整只读摘要且不执行恶意脚本', () async {
    final archive = _stExtensionZip();
    final repository = LocalStExtensionDiagnosisRepository(
      picker: () async => archive,
    );
    final expected = const StaticStExtensionDiagnostics().diagnose(archive);
    final diagnosis = (await repository.pickAndDiagnose())!;

    expect(diagnosis.kind, StExtensionKind.page);
    expect(diagnosis.manifest.displayName, 'synthetic extension');
    expect(diagnosis.manifest.requiredModules, ['vectors']);
    expect(diagnosis.manifest.optionalModules, ['caption']);
    expect(diagnosis.manifest.extensionDependencies, ['synthetic-dependency']);
    expect(diagnosis.manifest.minimumClientVersion, '1.12.0');
    expect(diagnosis.manifest.hasScript, isTrue);
    expect(diagnosis.capabilities, expected.capabilities);
    expect(diagnosis.blockers, expected.blockers);
    expect(diagnosis.fileCount, expected.fileCount);
    expect(diagnosis.uncompressedBytes, expected.uncompressedBytes);
    expect(diagnosis.scannedFileCount, expected.scannedFileCount);
    expect(diagnosis.scannedBytes, expected.scannedBytes);
    expect(diagnosis.canRunDirectly, isFalse);
    expect(diagnosis.canInstallAsNyxPlugin, isFalse);
    expect(diagnosis.isExhaustive, isFalse);
    expect(() => diagnosis.capabilities.clear(), throwsUnsupportedError);
    expect(
      () => diagnosis.manifest.requiredModules.clear(),
      throwsUnsupportedError,
    );
    expect(diagnosis.toString(), isNot(contains('private')));
  });

  test('可注入扫描器，仓库不改变选择器交出的包', () async {
    final archive = _stExtensionZip();
    final original = Uint8List.fromList(archive);
    final expected = const StaticStExtensionDiagnostics().diagnose(archive);
    var scans = 0;
    final repository = LocalStExtensionDiagnosisRepository(
      picker: () async => archive,
      diagnose: (bytes) async {
        expect(bytes, original);
        scans++;
        return expected;
      },
    );

    expect(await repository.pickAndDiagnose(), same(expected));
    expect(scans, 1);
    expect(archive, original);
  });

  test('选择器和扫描器异常统一脱敏并保留已知失败分类', () async {
    for (final fromPicker in [true, false]) {
      for (final failure in <Object>[
        const PluginPackageException('contents', 'private-url-and-key'),
        const PluginPackageException('private-url-and-key', 'private-url-and-key'),
        StateError('private-url-and-key'),
      ]) {
        final repository = LocalStExtensionDiagnosisRepository(
          picker: () async {
            if (fromPicker) {
              throw failure;
            }
            return _stExtensionZip();
          },
          diagnose: (_) async => throw failure,
        );
        await expectLater(
          repository.pickAndDiagnose(),
          throwsA(
            isA<PluginPackageException>()
                .having(
                  (error) => error.code,
                  'code',
                  failure is PluginPackageException && failure.code == 'contents'
                      ? 'contents'
                      : 'archive',
                )
                .having(
                  (error) => error.toString(),
                  'redacted error',
                  isNot(contains('private-url-and-key')),
                ),
          ),
        );
      }
    }
  });

  test('超限或过短包在进入扫描器之前拒绝', () async {
    var scans = 0;
    for (final bytes in [
      Uint8List(0),
      Uint8List(const PluginPackageLimits().archiveBytes + 1),
    ]) {
      final repository = LocalStExtensionDiagnosisRepository(
        picker: () async => bytes,
        diagnose: (_) async {
          scans++;
          return const StaticStExtensionDiagnostics().diagnose(
            _stExtensionZip(),
          );
        },
      );
      await expectLater(repository.pickAndDiagnose(), _failure('size'));
    }
    expect(scans, 0);
  });

  test('后台扫描继续拒绝 zip-slip、过深路径和畸形清单', () async {
    for (final path in [
      '../escape.js',
      '${List.filled(12, 'nested').join('/')}/escape.js',
    ]) {
      final repository = LocalStExtensionDiagnosisRepository(
        picker: () async => _stExtensionZip(
          extra: [ZipTestEntry(path, utf8.encode('throw 1;'))],
        ),
      );
      await expectLater(repository.pickAndDiagnose(), _failure('path'));
    }
    final malformed = LocalStExtensionDiagnosisRepository(
      picker: () async => testZip([
        ZipTestEntry('manifest.json', utf8.encode('{broken')),
      ]),
    );
    await expectLater(malformed.pickAndDiagnose(), _failure('manifest'));
  });

  test('后台扫描继续遵守脚本字节数和文件条目限制', () async {
    final hugeScript = LocalStExtensionDiagnosisRepository(
      picker: () async => _stExtensionZip(
        source: 'x' * (const PluginPackageLimits().jsBytes + 1),
      ),
    );
    await expectLater(hugeScript.pickAndDiagnose(), _failure('size'));
    final manyFiles = LocalStExtensionDiagnosisRepository(
      picker: () async => _stExtensionZip(
        extra: [
          for (var i = 0; i < const PluginPackageLimits().fileCount; i++)
            ZipTestEntry('assets/file_$i.json', utf8.encode('{}')),
        ],
      ),
    );
    await expectLater(manyFiles.pickAndDiagnose(), _failure('size'));
  });

  test('成功、失败和取消都不改变已有插件文件与授权记录', () async {
    final private = await Directory.systemTemp.createTemp(
      'nyx_st_diagnosis_registry_',
    );
    final pluginRepository = LocalPluginPackageRepository(
      storage: PluginPackageStorage(privateDirectory: () async => private),
    );

    try {
      final preview = await pluginRepository.preview(pluginZip());
      final installed = await pluginRepository.confirm(
        preview,
        grants: {PluginCapability.storageLocal},
      );
      final before = await _files(private);
      final success = LocalStExtensionDiagnosisRepository(
        picker: () async => _stExtensionZip(),
      );
      expect(await success.pickAndDiagnose(), isNotNull);
      final rejected = LocalStExtensionDiagnosisRepository(
        picker: () async => testZip([
          ZipTestEntry('manifest.json', utf8.encode('{broken')),
        ]),
      );
      await expectLater(rejected.pickAndDiagnose(), _failure('manifest'));
      final cancelled = LocalStExtensionDiagnosisRepository(
        picker: () async => null,
      );
      expect(await cancelled.pickAndDiagnose(), isNull);
      expect(await _files(private), before);
      final after = (await pluginRepository.listInstalled()).single;
      expect(after.digest, installed.digest);
      expect(after.grantedCapabilities, installed.grantedCapabilities);
    } finally {
      if (await private.exists()) {
        await private.delete(recursive: true);
      }
    }
  });
}
