// MVU 第一方插件的清单标识、版本与依赖声明：依赖酒馆格式插件，功能不进入核心。
import 'package:nyx/features/tavern_format_plugin/domain/tavern_format_plugin_ids.dart';

abstract final class MvuPluginIds {
  /// 与酒馆格式插件同级的清单 ID 约定，只允许 `[a-z0-9_-]`。
  static const manifestId = TavernFormatPluginIds.mvuManifestId;
  static const version = '1.0.0';

  /// 本插件依赖酒馆格式插件；酒馆助手插件落地后在其上插入依赖链。
  static const dependencies = TavernFormatPluginIds.dependency;
}
