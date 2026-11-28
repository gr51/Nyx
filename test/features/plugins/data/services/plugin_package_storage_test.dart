// 验证插件发布与收据恢复按 ABI 限制能力，并保持授权集合精确匹配。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_storage.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';

import '../../plugin_package_fixture.dart';

void main() {
  late Directory private;
  late PluginPackageStorage storage;
  const validator = PluginArchiveValidator();
  final capabilityRejected = throwsA(
    isA<PluginPackageException>().having(
      (error) => error.code,
      'code',
      'capability',
    ),
  );
  final receiptRejected = throwsA(
    isA<PluginPackageException>().having(
      (error) => error.code,
      'code',
      'storage',
    ),
  );

  setUp(() async {
    private = await Directory.systemTemp.createTemp('nyx_plugin_abi_test_');
    storage = PluginPackageStorage(privateDirectory: () async => private);
  });
  tearDown(() async {
    await private.delete(recursive: true);
  });

  File receiptFile(String digest) => File(
    '${private.path}/plugins-v1/sample_plugin/$digest/.installation.json',
  );

  for (final abiVersion in [PluginApi.abiVersion, PluginApi.abiVersionV2]) {
    test('ABI v$abiVersion 全部支持能力可发布、恢复收据并读取运行时文件', () async {
      final grants = PluginApi.supportedCapabilitiesForAbi(abiVersion);
      final package = validator.validate(
        pluginZip(
          manifest: {
            ...pluginManifest(),
            'abiVersion': abiVersion,
            'capabilities': grants.map((item) => item.id).toList(),
          },
        ),
      );

      final installed = await storage.publish(package, grants: grants);
      expect(installed.grantedCapabilities, grants);
      final reopened = PluginPackageStorage(
        privateDirectory: () async => private,
      );
      final restored = (await reopened.listInstalled()).single;
      expect(restored.manifest.abiVersion, abiVersion);
      expect(restored.manifest.capabilities, grants);
      expect(restored.grantedCapabilities, grants);
      expect(restored.digest, package.digest);
      expect(
        await reopened.readRuntimeFiles('sample_plugin', package.digest),
        package.files,
      );
    });

    test('ABI v$abiVersion 发布拒绝缺失、额外及等量替换的授权且零写入', () async {
      final package = validator.validate(
        pluginZip(manifest: {...pluginManifest(), 'abiVersion': abiVersion}),
      );
      for (final grants in <Set<PluginCapability>>[
        {},
        {PluginCapability.storageLocal, PluginCapability.chatRead},
        {PluginCapability.chatRead},
        {PluginCapability.storageLocal, PluginCapability.variablesRead},
      ]) {
        await expectLater(
          storage.publish(package, grants: grants),
          capabilityRejected,
        );
        expect(await private.list().toList(), isEmpty);
      }
    });

    test('ABI v$abiVersion 收据拒绝缺失、额外、等量替换及重复授权', () async {
      final package = validator.validate(
        pluginZip(manifest: {...pluginManifest(), 'abiVersion': abiVersion}),
      );
      await storage.publish(package, grants: {PluginCapability.storageLocal});
      final receipt = receiptFile(package.digest);
      final original = await receipt.readAsString();
      final value = jsonDecode(original) as Map<String, dynamic>;
      for (final grants in [
        <String>[],
        ['storage.local', 'chat.read'],
        ['chat.read'],
        ['storage.local', 'storage.local'],
      ]) {
        value['grants'] = grants;
        await receipt.writeAsString(jsonEncode(value));
        await expectLater(storage.listInstalled(), receiptRejected);
        await expectLater(
          storage.readRuntimeFiles('sample_plugin', package.digest),
          receiptRejected,
        );
      }
      await receipt.writeAsString(original);
      expect((await storage.listInstalled()).single.grantedCapabilities, {
        PluginCapability.storageLocal,
      });
    });
  }

  test('ABI v1 包和收据均拒绝每一项 v2 扩展能力，即使声明与授权一致', () async {
    final package = validator.validate(pluginZip());
    await storage.publish(package, grants: {PluginCapability.storageLocal});
    final receipt = receiptFile(package.digest);
    final original = await receipt.readAsString();
    final value = jsonDecode(original) as Map<String, dynamic>;
    final manifest = value['manifest'] as Map<String, dynamic>;
    final extendedCapabilities = PluginApi.supportedCapabilitiesForAbi(
      PluginApi.abiVersionV2,
    ).difference(PluginApi.supportedCapabilitiesForAbi(PluginApi.abiVersion));
    expect(extendedCapabilities, isNotEmpty);
    for (final capability in extendedCapabilities) {
      expect(
        () => validator.validate(
          pluginZip(manifest: pluginManifest(capabilities: [capability.id])),
        ),
        capabilityRejected,
      );
      manifest['capabilities'] = [capability.id];
      value['grants'] = [capability.id];
      await receipt.writeAsString(jsonEncode(value));
      await expectLater(storage.listInstalled(), capabilityRejected);
      await expectLater(
        storage.readRuntimeFiles('sample_plugin', package.digest),
        capabilityRejected,
      );
    }
    await receipt.writeAsString(original);
    expect((await storage.listInstalled()).single.grantedCapabilities, {
      PluginCapability.storageLocal,
    });
  });
}
