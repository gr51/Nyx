// 酒馆助手第一方插件：声明依赖酒馆格式插件，注册卡片运行时并把卡片内置视图交给核心扩展点。
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'domain/tavern_helper_card_runtime.dart';
import 'domain/tavern_helper_plugin_ids.dart';
import 'presentation/widgets/tavern_helper_card_surface.dart';

abstract final class TavernHelperNativePlugin {
  static const id = TavernHelperPluginIds.manifestId;

  /// 核心按协议索取卡片内置视图时使用；与卡片运行时接管同一组协议。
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
    nyx.extensions.registerCardRuntime(const TavernHelperCardRuntime());
  }
}
