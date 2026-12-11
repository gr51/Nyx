// 为兼容卡片面装配当前角色的托管静态素材和获准会话的应用包脚本。
import 'dart:typed_data';

import 'package:nyx/core/platform/script_sandbox/sandbox_assets.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_offline_catalog.dart';
import 'package:nyx/features/library/data/services/character_offline_assets.dart';
import 'package:nyx/features/library/data/services/character_offline_image.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

const _maxCachedCharacters = 6;
final _offlineAssetCache = <String, Map<String, Uint8List>>{};

Map<String, Uint8List> _compatibilityResources(
  Map<String, Uint8List> resources,
) => {
  for (final entry in resources.entries)
    if (!characterOfflineAudioExtensions.contains(
          characterOfflineImageExtension(entry.key),
        ) &&
        isCompatibilityAssetPath('character/${entry.key}'))
      entry.key: entry.value,
};

Future<SandboxAssets> loadChatCardAssets(
  CharacterRepository? repository,
  CharacterCard character, {
  bool includeBundledScripts = false,
}) async {
  var assets = compatibilityOfflineAssets();
  if (character.isLibraryManaged && repository is CharacterOfflineAssetRepository) {
    final cacheKey = '${identityHashCode(repository)}:${character.id}';
    final cached = _offlineAssetCache.remove(cacheKey);
    if (cached != null) {
      _offlineAssetCache[cacheKey] = cached;
      assets = compatibilityOfflineAssets(
        characterResources: _compatibilityResources(cached),
        reviewedScripts: assets.scriptManifest,
      );
    } else {
      try {
        final resources = await (repository as CharacterOfflineAssetRepository)
            .loadOfflineAssets(character.id);
        if (_offlineAssetCache.length >= _maxCachedCharacters) {
          _offlineAssetCache.remove(_offlineAssetCache.keys.first);
        }
        _offlineAssetCache[cacheKey] = resources;
        assets = compatibilityOfflineAssets(
          characterResources: _compatibilityResources(resources),
          reviewedScripts: assets.scriptManifest,
        );
      } on Exception {
        // 卡片仍可阅读；缺失素材由渲染面报告，不联网补全。
      }
    }
  }
  if (!includeBundledScripts) return assets;

  final staticBytes = assets.files.values.fold<int>(
    0,
    (bytes, Uint8List resource) => bytes + resource.lengthInBytes,
  );
  final scripts = await loadCompatibilityBundledScripts(
    availableBytes: compatibilityMaxTotalAssetBytes - staticBytes,
  );
  return scripts.entries.isEmpty
      ? assets
      : SandboxAssets(files: assets.files, scriptManifest: scripts);
}
