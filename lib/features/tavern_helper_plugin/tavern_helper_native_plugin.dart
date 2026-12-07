// 酒馆助手插件入口，登记卡片运行协议和会话视图。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'domain/tavern_helper_card_runtime.dart';
import 'domain/tavern_helper_plugin_ids.dart';
import 'presentation/widgets/tavern_helper_card_surface.dart';

abstract final class TavernHelperNativePlugin {
  static const id = TavernHelperPluginIds.manifestId;
  static const cardSurface = TavernHelperCardSurface();

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '酒馆助手',
    version: TavernHelperPluginIds.version,
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      permissions: {'chat.read', 'chat.write'},
      dependencies: TavernHelperPluginIds.dependencies().dependencies,
    ),
  );

  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext nyx,
  ) async {
    nyx.extensions.registerCardRuntime(
      const TavernHelperCardRuntime(cardSurface: cardSurface),
    );
  }
}
