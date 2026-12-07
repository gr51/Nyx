// 为显式注入的原生 SDK 扩展缓存注册配置，预装业务插件由包运行时加载。
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';

final class AppPluginComposition {
  AppPluginComposition({BuiltinNativePluginCatalog? catalog})
    : catalog = catalog ?? BuiltinNativePluginCatalog();

  final BuiltinNativePluginCatalog catalog;
  final _configurations = <String, AppSessionPluginConfiguration>{};

  /// 同一启用集合复用注册对象，避免页面重建导致会话插件重新挂载。
  AppSessionPluginConfiguration forEnabled(Set<String> enabledIds) {
    final sorted = enabledIds.toList()..sort();
    final key = sorted.join('|');
    return _configurations.putIfAbsent(key, () {
      final registrations = ChatNativePluginHost.builtinRegistrations(
        catalog: catalog,
        enabledIds: enabledIds,
      );
      return AppSessionPluginConfiguration(registrations: registrations);
    });
  }
}

/// 应用启用的内置插件入口。
final class AppSessionPluginConfiguration {
  const AppSessionPluginConfiguration({required this.registrations});

  final List<ChatNativePluginRegistration> registrations;
}
