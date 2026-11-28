// 用临时私有目录验证插件预览零写入、显式授权、原子落盘、配额与同 ID 拒绝覆盖。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_storage.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';

import '../../plugin_package_fixture.dart';

void main() {
  late Directory private;
  late LocalPluginPackageRepository repository;
  LocalPluginPackageRepository make({
    int maxBytes = 128 * 1024 * 1024,
    int maxInstalled = 64,
  }) => LocalPluginPackageRepository(
    storage: PluginPackageStorage(
      privateDirectory: () async => private,
      maxBytes: maxBytes,
      maxInstalled: maxInstalled,
    ),
  );
  const grants = {PluginCapability.storageLocal};
  final rejected = throwsA(isA<PluginPackageException>());

  setUp(() async {
    private = await Directory.systemTemp.createTemp('nyx_plugin_test_');
    repository = make();
  });
  tearDown(() async {
    if (await private.exists()) await private.delete(recursive: true);
  });

  test('预览零写入，确认后只在固定 id/digest 目录发布且可重新加载', () async {
    final preview = await repository.preview(pluginZip());
    expect(preview.previousDigest, isNull);
    expect(await private.list().toList(), isEmpty);
    expect(await repository.listInstalled(), isEmpty);
    final installation = await repository.confirm(preview, grants: grants);
    final version = Directory(
      '${private.path}/plugins-v1/sample_plugin/${preview.digest}',
    );
    expect(await version.exists(), isTrue);
    expect(
      await File('${version.path}/main.mjs').readAsString(),
      contains('installation must never execute'),
    );
    expect(installation.grantedCapabilities, grants);
    final restored = (await make().listInstalled()).single;
    expect(restored.digest, preview.digest);
    expect(restored.manifest.entry, 'main.mjs');
    expect(restored.grantedCapabilities, grants);
    expect(
      (await version.parent.list().toList()).map(
        (item) => item.path.replaceAll('\\', '/'),
      ),
      [version.path.replaceAll('\\', '/')],
    );
  });

  test('ABI v2 包预览、授权安装并从收据恢复权限及清单字段', () async {
    const v2Grants = {
      PluginCapability.variablesRead,
      PluginCapability.tablesRead,
      PluginCapability.eventsSubscribe,
      PluginCapability.commandsRegister,
    };
    final manifest = <String, Object?>{
      ...pluginManifest(),
      'abiVersion': PluginApi.abiVersionV2,
      'minAppVersion': '2.1.0',
      'capabilities': v2Grants.map((item) => item.id).toList(),
      'contributions': {
        'slots': ['composerToolbar'],
        'settingsSchema': [
          {'key': 'enabled', 'label': 'Enabled', 'type': 'toggle'},
        ],
      },
    };
    final preview = await repository.preview(pluginZip(manifest: manifest));
    expect(preview.manifest.abiVersion, PluginApi.abiVersionV2);
    expect(preview.manifest.minAppVersion, '2.1.0');
    expect(preview.manifest.capabilities, v2Grants);

    final installed = await repository.confirm(preview, grants: v2Grants);
    expect(installed.grantedCapabilities, v2Grants);
    final restored = (await make().listInstalled()).single;
    expect(restored.grantedCapabilities, v2Grants);
    expect(restored.manifest.abiVersion, PluginApi.abiVersionV2);
    expect(restored.manifest.minAppVersion, '2.1.0');
    expect(restored.manifest.contributions?['slots'], ['composerToolbar']);
  });

  test('包内读取支持辅助 ESM，并拒绝任意路径、收据及失效 digest', () async {
    final preview = await repository.preview(
      pluginZip(
        extra: [
          ZipTestEntry('lib/helper.mjs', [1, 2, 3], method: 8),
        ],
      ),
    );
    await repository.confirm(preview, grants: grants);
    final helper = await repository.readFile(
      'sample_plugin',
      preview.digest,
      'lib/helper.mjs',
    );
    expect(helper, [1, 2, 3]);
    expect(() => helper[0] = 4, throwsUnsupportedError);
    for (final path in [
      '../escape',
      '/absolute',
      r'lib\helper.mjs',
      '.installation.json',
      'C:/escape',
    ]) {
      await expectLater(
        repository.readFile('sample_plugin', preview.digest, path),
        rejected,
      );
    }
    await expectLater(
      repository.readFile('../escape', preview.digest, 'main.mjs'),
      rejected,
    );
    await expectLater(
      repository.readFile('sample_plugin', '0' * 64, 'main.mjs'),
      rejected,
    );
    await repository.remove('sample_plugin', expectedDigest: preview.digest);
    await expectLater(
      repository.readFile('sample_plugin', preview.digest, 'lib/helper.mjs'),
      rejected,
    );
  });

  test('运行时文件映射只返回安装索引，包含 helper ESM 并核验哈希', () async {
    final preview = await repository.preview(
      pluginZip(
        extra: [
          ZipTestEntry('lib/helper.mjs', [1, 2, 3], method: 8),
        ],
      ),
    );
    await repository.confirm(preview, grants: grants);
    final version = Directory(
      '${private.path}/plugins-v1/sample_plugin/${preview.digest}',
    );
    await File('${version.path}/unindexed.mjs').writeAsBytes([4, 5, 6]);
    final files = await repository.readRuntimeFiles(
      'sample_plugin',
      preview.digest,
    );
    expect(files.keys.toSet(), {'manifest.json', 'main.mjs', 'lib/helper.mjs'});
    expect(files['lib/helper.mjs'], [1, 2, 3]);
    expect(files.containsKey('.installation.json'), isFalse);
    expect(() => files.clear(), throwsUnsupportedError);
    expect(() => files['lib/helper.mjs']![0] = 4, throwsUnsupportedError);
    await expectLater(
      repository.readFile('sample_plugin', preview.digest, 'unindexed.mjs'),
      rejected,
    );
    await File('${version.path}/lib/helper.mjs').writeAsBytes([1, 2, 4]);
    await expectLater(
      repository.readFile('sample_plugin', preview.digest, 'lib/helper.mjs'),
      rejected,
    );
    await expectLater(
      repository.readRuntimeFiles('sample_plugin', preview.digest),
      rejected,
    );
    await expectLater(
      repository.readRuntimeFiles('sample_plugin', '0' * 64),
      rejected,
    );
  });

  test('运行时读取拒绝安装文件符号链接，不读取外部目标', () async {
    final preview = await repository.preview(pluginZip());
    await repository.confirm(preview, grants: grants);
    final file = File(
      '${private.path}/plugins-v1/sample_plugin/${preview.digest}/main.mjs',
    );
    final original = await file.readAsBytes();
    final outside = File('${private.path}/outside.txt');
    await outside.writeAsString('private target');
    await file.delete();
    final link = Link(file.path);
    try {
      await link.create(outside.path);
    } on FileSystemException {
      await file.writeAsBytes(original);
      markTestSkipped('当前系统不允许创建符号链接');
      return;
    }
    try {
      await expectLater(
        repository.readRuntimeFiles('sample_plugin', preview.digest),
        rejected,
      );
      await expectLater(
        repository.readFile('sample_plugin', preview.digest, 'main.mjs'),
        rejected,
      );
      expect(await outside.readAsString(), 'private target');
    } finally {
      await link.delete();
      await file.writeAsBytes(original);
    }
  });

  test('确认必须给出精确显式授权且只消费本仓库的未使用预览', () async {
    var preview = await repository.preview(pluginZip());
    await expectLater(repository.confirm(preview, grants: {}), rejected);
    expect(await private.list().toList(), isEmpty);
    await expectLater(repository.confirm(preview, grants: grants), rejected);
    preview = await repository.preview(pluginZip());
    await expectLater(
      repository.confirm(
        preview,
        grants: {...grants, PluginCapability.chatRead},
      ),
      rejected,
    );
    final otherPreview = await make().preview(pluginZip());
    await expectLater(
      repository.confirm(otherPreview, grants: grants),
      rejected,
    );
    final forged = PluginInstallPreview(
      manifest: preview.manifest,
      digest: preview.digest,
      fileCount: 2,
      uncompressedBytes: 1,
    );
    await expectLater(repository.confirm(forged, grants: grants), rejected);
  });

  test('后续预览使旧预览失效，外部修改包字节不影响预览快照', () async {
    final bytes = pluginZip();
    final first = await repository.preview(bytes);
    final second = await repository.preview(bytes);
    bytes.fillRange(0, bytes.length, 0);
    await expectLater(repository.confirm(first, grants: grants), rejected);
    final installed = await repository.confirm(second, grants: grants);
    expect(installed.digest, second.digest);
  });

  test('无权限包可经显式确认安装，不隐式增加授权', () async {
    final preview = await repository.preview(
      pluginZip(manifest: pluginManifest(capabilities: [])),
    );
    final installed = await repository.confirm(preview, grants: {});
    expect(installed.grantedCapabilities, isEmpty);
  });

  test('同 ID 改版拒绝覆盖，无 CAS 的旧预览也拒绝', () async {
    final first = await repository.preview(pluginZip());
    await repository.confirm(first, grants: grants);
    var changed = await repository.preview(
      pluginZip(manifest: pluginManifest(version: '2.0.0')),
    );
    expect(changed.previousDigest, first.digest);
    await expectLater(repository.confirm(changed, grants: grants), rejected);
    changed = await repository.preview(
      pluginZip(manifest: pluginManifest(version: '2.0.0')),
    );
    await expectLater(
      repository.confirm(changed, grants: grants, expectedDigest: first.digest),
      rejected,
    );
    expect((await repository.listInstalled()).single.digest, first.digest);
    final same = await repository.preview(pluginZip());
    final idempotent = await repository.confirm(
      same,
      grants: grants,
      expectedDigest: first.digest,
    );
    expect(idempotent.digest, first.digest);
  });

  test('两个仓库并发确认只发布一个版本，另一个拒绝陈旧 expectedDigest', () async {
    final second = make();
    final firstPreview = await repository.preview(pluginZip());
    final secondPreview = await second.preview(pluginZip());
    final results = await Future.wait([
      repository
          .confirm(firstPreview, grants: grants)
          .then<Object>((item) => item, onError: (Object error) => error),
      second
          .confirm(secondPreview, grants: grants)
          .then<Object>((item) => item, onError: (Object error) => error),
    ]);
    expect(results.whereType<PluginInstallation>().length, 1);
    expect(results.whereType<PluginPackageException>().length, 1);
    expect((await repository.listInstalled()).length, 1);
  });

  test('CAS 卸载拒绝无效身份和旧 digest，确认卸载后允许重新安装改版', () async {
    final first = await repository.preview(pluginZip());
    await repository.confirm(first, grants: grants);
    await expectLater(
      repository.remove('../escape', expectedDigest: first.digest),
      rejected,
    );
    await expectLater(
      repository.remove('sample_plugin', expectedDigest: '0' * 64),
      rejected,
    );
    expect((await repository.listInstalled()).length, 1);
    await repository.remove('sample_plugin', expectedDigest: first.digest);
    expect(await repository.listInstalled(), isEmpty);
    final second = await repository.preview(
      pluginZip(manifest: pluginManifest(version: '2.0.0')),
    );
    await repository.confirm(second, grants: grants);
    expect((await repository.listInstalled()).single.manifest.version, '2.0.0');
  });

  test('限制落盘容量与安装数量，不留下可见半包', () async {
    final tiny = make(maxBytes: 1);
    final preview = await tiny.preview(pluginZip());
    await expectLater(tiny.confirm(preview, grants: grants), rejected);
    expect(await repository.listInstalled(), isEmpty);
    final full = make(maxInstalled: 0);
    final again = await full.preview(pluginZip());
    await expectLater(full.confirm(again, grants: grants), rejected);
    expect(await repository.listInstalled(), isEmpty);
    expect(
      await Directory('${private.path}/plugins-v1/sample_plugin').exists(),
      isFalse,
    );
  });

  test('不可写私有根目录以明确存储错误拒绝，不改变外部文件', () async {
    final blocker = File('${private.path}/blocker');
    await blocker.writeAsString('keep');
    final broken = LocalPluginPackageRepository(
      storage: PluginPackageStorage(
        privateDirectory: () async => Directory(blocker.path),
      ),
    );
    await expectLater(broken.preview(pluginZip()), rejected);
    expect(await blocker.readAsString(), 'keep');
  });

  test('损坏安装记录与未知根条目拒绝加载，不静默扩大权限', () async {
    final preview = await repository.preview(pluginZip());
    await repository.confirm(preview, grants: grants);
    final receipt = File(
      '${private.path}/plugins-v1/sample_plugin/${preview.digest}/.installation.json',
    );
    final original = await receipt.readAsString();
    await receipt.writeAsString(
      original.replaceFirst('storage.local', 'chat.read'),
    );
    await expectLater(repository.listInstalled(), rejected);
    await receipt.writeAsString(original);
    await File('${private.path}/plugins-v1/unknown.txt')
        .writeAsBytes(Uint8List(0));
    await expectLater(repository.listInstalled(), rejected);
  });

  test('私有根符号链接拒绝读取和发布', () async {
    final outside = await Directory.systemTemp.createTemp(
      'nyx_plugin_outside_',
    );
    final link = Link('${private.path}/plugins-v1');
    try {
      await link.create(outside.path);
    } on FileSystemException {
      await outside.delete(recursive: true);
      markTestSkipped('当前系统不允许创建符号链接');
      return;
    }
    try {
      await expectLater(repository.preview(pluginZip()), rejected);
      expect(await outside.list().toList(), isEmpty);
    } finally {
      await link.delete();
      await outside.delete(recursive: true);
    }
  });

  test('私有目录位于符号链接父目录下仍可安装和读取', () async {
    final actualParent = Directory('${private.path}/actual')..createSync();
    final aliasParent = Link('${private.path}/alias');
    final linkedPrivate = Directory('${aliasParent.path}/plugin-private');
    try {
      await aliasParent.create(actualParent.path);
    } on FileSystemException {
      markTestSkipped('当前系统不允许创建符号链接');
      return;
    }
    try {
      final linkedRepository = LocalPluginPackageRepository(
        storage: PluginPackageStorage(
          privateDirectory: () async => linkedPrivate,
        ),
      );
      final preview = await linkedRepository.preview(pluginZip());
      await linkedRepository.confirm(preview, grants: grants);

      expect(await linkedRepository.listInstalled(), hasLength(1));
      expect(
        (await linkedRepository.readRuntimeFiles(
          'sample_plugin',
          preview.digest,
        )).keys,
        contains('main.mjs'),
      );
    } finally {
      await aliasParent.delete();
    }
  });

  test('插件根内的目录符号链接拒绝加载且不读取外部目录', () async {
    final root = Directory('${private.path}/plugins-v1')..createSync();
    final outside = Directory('${private.path}/outside')..createSync();
    final link = Link('${root.path}/sample_plugin');
    try {
      await link.create(outside.path);
    } on FileSystemException {
      markTestSkipped('当前系统不允许创建符号链接');
      return;
    }
    try {
      await expectLater(repository.listInstalled(), rejected);
      expect(await outside.list().toList(), isEmpty);
    } finally {
      await link.delete();
    }
  });
}
