// 为兼容卡片面装配当前角色的托管静态素材和获准会话的应用包脚本。
import 'dart:typed_data';

import 'package:nyx/core/platform/script_sandbox/compatibility_assets.dart';
import 'package:nyx/core/platform/script_sandbox/compatibility_offline_catalog.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

Future<CompatibilityAssets> loadChatCardAssets(
  CharacterRepository? repository,
  CharacterCard character, {
  bool includeBundledScripts = false,
}) async {
  var assets = compatibilityOfflineAssets();
  if (character.isLibraryManaged && repository is CharacterOfflineAssetRepository) {
    try {
      final resources = await (repository as CharacterOfflineAssetRepository)
          .loadOfflineAssets(character.id);
      assets = compatibilityOfflineAssets(
        characterResources: resources,
        reviewedScripts: assets.scriptManifest,
      );
    } on Exception {
      // 卡片仍可阅读；缺失素材由渲染面报告，不联网补全。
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
      : CompatibilityAssets(files: assets.files, scriptManifest: scripts);
}
