// 提供内存插件包仓库与样例清单，不读取压缩包、平台文件或插件运行时。
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_manifest.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';

final samplePluginManifest = PluginManifest(
  schemaVersion: 1,
  abiVersion: 1,
  id: 'sample_plugin',
  name: '本地插件',
  version: '1.0.0',
  entry: 'main.mjs',
  capabilities: {PluginCapability.storageLocal},
);
final samplePluginDigest = 'a' * 64;
PluginInstallation samplePluginInstallation() => PluginInstallation(
  manifest: samplePluginManifest,
  digest: samplePluginDigest,
  installedAt: DateTime.utc(2026),
  grantedCapabilities: samplePluginManifest.capabilities,
);

final class MemoryPluginPackageRepository implements PluginPackageRepository {
  final installed = <PluginInstallation>[];
  int previews = 0;
  int confirms = 0;
  int removals = 0;
  bool failPreview = false;
  Set<PluginCapability>? lastGrants;
  String? lastExpectedDigest;
  @override
  Future<List<PluginInstallation>> listInstalled() async => List.of(installed);
  @override
  Future<PluginInstallPreview> preview(List<int> bytes) async {
    previews++;
    if (failPreview) throw const PluginPackageException('entry', '插件入口文件不存在');
    return PluginInstallPreview(
      manifest: samplePluginManifest,
      digest: samplePluginDigest,
      fileCount: 2,
      uncompressedBytes: 1024,
    );
  }

  @override
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  }) async {
    confirms++;
    lastGrants = Set.of(grants);
    lastExpectedDigest = expectedDigest;
    final result = samplePluginInstallation();
    installed.add(result);
    return result;
  }

  @override
  Future<Map<String, List<int>>> readRuntimeFiles(
    String id,
    String digest,
  ) async => throw UnimplementedError();

  @override
  Future<List<int>> readFile(
    String id,
    String digest,
    String relativePath,
  ) async => throw UnimplementedError();

  @override
  Future<void> remove(String id, {required String expectedDigest}) async {
    if (id != samplePluginManifest.id || expectedDigest != samplePluginDigest) {
      throw StateError('Unexpected plugin removal');
    }
    removals++;
    installed.clear();
  }
}
