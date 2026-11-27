// 仅把当前角色托管的图和字体交给卡片面，不读取卡片提供的磁盘路径。
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_offline_catalog.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

Future<CompatibilityAssets> loadChatCardAssets(
  CharacterRepository? repository,
  CharacterCard character,
) async {
  if (character.isLibraryManaged && repository is CharacterOfflineAssetRepository) {
    try {
      final resources = await (repository as CharacterOfflineAssetRepository)
          .loadOfflineAssets(character.id);
      return compatibilityOfflineAssets(characterResources: resources);
    } on Exception {
      // 卡片仍可阅读；缺失素材由渲染面报告，不联网补全。
    }
  }
  return compatibilityOfflineAssets();
}
