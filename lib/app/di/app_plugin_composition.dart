// 在应用组合根登记随应用提供的插件，并为工坊与聊天提供稳定运行配置。
import 'package:nyx/features/mvu_plugin/mvu_native_plugin.dart';
import 'package:nyx/features/native_card_plugins/native_card_plugins.dart';
import 'package:nyx/features/phone_plugin/phone_native_plugin.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/dynamic_story_events_native_plugin.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_surface_runtime.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/tavern_format_plugin/tavern_format_native_plugin.dart';
import 'package:nyx/features/tavern_helper_plugin/tavern_helper_native_plugin.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/widgets/tavern_helper_card_surface.dart';

final class AppPluginComposition {
  AppPluginComposition({BuiltinNativePluginCatalog? catalog})
    : catalog =
          catalog ?? BuiltinNativePluginCatalog(entries: _builtinEntries());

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
      final runnableIds = ChatNativePluginHost.runnableReleases(
        registrations.map((registration) => registration.release),
      ).map((release) => release.manifest.id).toSet();
      return AppSessionPluginConfiguration(
        registrations: registrations,
        cardSurfaces: List.unmodifiable([
          for (final entry in catalog.entries)
            if (runnableIds.contains(entry.id) &&
                entry.cardSurface is ChatCardSurfaceRuntime)
              entry.cardSurface as ChatCardSurfaceRuntime,
        ]),
      );
    });
  }

  static List<BuiltinNativePluginEntry> _builtinEntries() => [
    BuiltinNativePluginEntry(
      manifest: TavernFormatNativePlugin.manifest(),
      entrypoint: TavernFormatNativePlugin.start,
      summary: '导入酒馆预设、世界书与正则，并把当前会话导出为酒馆 JSONL 聊天记录。酒馆助手与 MVU 插件依赖它。',
      replacesStWorkflow: '酒馆资源导入与聊天记录导出',
    ),
    BuiltinNativePluginEntry(
      manifest: TavernHelperNativePlugin.manifest(),
      entrypoint: TavernHelperNativePlugin.start,
      summary: '承接酒馆角色卡的助手脚本、消息与变量协议，按原有授权边界挂载卡片内置视图。',
      replacesStWorkflow: '酒馆助手 / JSR 脚本与卡片视图',
      cardSurface: const TavernHelperCardSurface(),
      cardProtocols: const TavernHelperCardSurface().protocols,
    ),
    BuiltinNativePluginEntry(
      manifest: MvuNativePlugin.manifest(),
      entrypoint: MvuNativePlugin.start,
      summary: '解析酒馆变量更新指令，把结果投影进当前会话变量；禁用后原生卡状态栏不再随回复更新。',
      replacesStWorkflow: '酒馆 MVU 变量更新与状态栏同步',
    ),
    for (final plugin in nativeCardBuiltinPlugins)
      BuiltinNativePluginEntry(
        manifest: plugin.manifest,
        entrypoint: plugin.entrypoint,
        summary: plugin.summary,
        replacesStWorkflow: plugin.replacesStWorkflow,
      ),
    BuiltinNativePluginEntry(
      manifest: PhoneNativePlugin.manifest(),
      entrypoint: PhoneNativePlugin.start,
      summary: '会话内的原生小手机：消息、联系人、动态与备忘，模型的结构化手机事件写入手机，手机聊天注入提示词。',
      replacesStWorkflow: '小手机 / 手机聊天类前端卡片',
      defaultEnabled: false,
    ),
    BuiltinNativePluginEntry(
      manifest: DynamicStoryEventsNativePlugin.manifest(),
      entrypoint: DynamicStoryEventsNativePlugin.start,
      summary: '在关键回合独立推演剧情事件与分支转折，支持冷却与单轮提示注入。',
      replacesStWorkflow: 'JSR / TSE 动态事件推演与提示注入',
      defaultEnabled: false,
    ),
  ];
}

/// 聊天只接收入口与展示契约，不负责选择或构造具体插件。
final class AppSessionPluginConfiguration {
  const AppSessionPluginConfiguration({
    required this.registrations,
    required this.cardSurfaces,
  });

  final List<ChatNativePluginRegistration> registrations;
  final List<ChatCardSurfaceRuntime> cardSurfaces;
}
