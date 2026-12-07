// 酒馆助手卡运行时：接管酒馆格式角色卡的脚本与内置视图，并交给插件自己的卡片表面。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_surface_runtime.dart';

import 'tavern_helper_plugin_ids.dart';

final class TavernHelperCardRuntime implements ChatNativeCardRuntime {
  const TavernHelperCardRuntime({required this.cardSurface});

  @override
  final ChatCardSurfaceRuntime cardSurface;

  @override
  String get pluginId => TavernHelperPluginIds.manifestId;

  @override
  Set<String> get protocols => TavernHelperPluginIds.protocols;

  /// 核心交出卡片与协议；脚本和界面由插件展示层按会话自行挂载，这里只确认接管范围。
  @override
  void attach(NyxCardRuntimeRequest request) {
    if (!protocols.contains(request.protocol)) {
      throw ArgumentError.value(request.protocol, 'protocol', '不是酒馆助手接管的协议');
    }
  }
}
