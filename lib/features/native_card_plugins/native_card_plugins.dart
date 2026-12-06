// 原生卡 L4 插件统一导出：开场选择、角色编队、增强状态栏的清单、启动入口与配置绑定。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../plugins/domain/models/plugin_abi_v2.dart';
import '../plugins/domain/services/nyx_plugin_sdk.dart';
import 'presentation/services/opening_selector_plugin.dart';
import 'presentation/services/roster_selector_plugin.dart';
import 'presentation/services/status_hud_plugin.dart';

export 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart'
    show NativeCardPluginConfigs, nativeCardPluginsVariable;

export 'presentation/services/opening_selector_plugin.dart'
    show OpeningSelectorPlugin;
export 'presentation/services/roster_selector_plugin.dart'
    show RosterSelectorPlugin;
export 'presentation/services/status_hud_plugin.dart' show StatusHudPlugin;
export 'presentation/widgets/nyx_interactive_primitives.dart';

/// 单个原生卡插件的目录条目，字段与 `BuiltinNativePluginEntry` 构造参数一一对应。
final class NativeCardBuiltinPlugin {
  const NativeCardBuiltinPlugin({
    required this.manifest,
    required this.entrypoint,
    required this.summary,
    required this.replacesStWorkflow,
    required this.configAlias,
  });

  final PluginManifestV2 manifest;
  final NyxPluginEntrypoint entrypoint;
  final String summary;
  final String replacesStWorkflow;

  /// 卡片 `native.plugins` 中可使用的点分键。
  final String configAlias;

  String get id => manifest.id;

  /// 与内置目录一致的发布标识。
  NyxPluginRelease release() => NyxPluginRelease(
    manifest: manifest,
    digest: sha256
        .convert(utf8.encode('nyx:${manifest.id}:${manifest.version}'))
        .toString(),
  );
}

/// 构建三个插件的条目；每个清单都先经 `PluginManifestV2.validate()` 校验。
List<NativeCardBuiltinPlugin> buildNativeCardBuiltinPlugins() {
  final plugins = [
    NativeCardBuiltinPlugin(
      manifest: OpeningSelectorPlugin.manifest(),
      entrypoint: OpeningSelectorPlugin.start,
      summary: '开局前按身份、地点、路线、难度等维度选择，结果写入会话变量并注入开局设定。',
      replacesStWorkflow: '开场白分支选择与开局变量初始化脚本',
      configAlias: OpeningSelectorPlugin.configAlias,
    ),
    NativeCardBuiltinPlugin(
      manifest: RosterSelectorPlugin.manifest(),
      entrypoint: RosterSelectorPlugin.start,
      summary: '从卡片角色池筛选并编组在场队员，编队写入变量并注入在场角色摘要。',
      replacesStWorkflow: '多角色卡的角色切换与组队状态脚本',
      configAlias: RosterSelectorPlugin.configAlias,
    ),
    NativeCardBuiltinPlugin(
      manifest: StatusHudPlugin.manifest(),
      entrypoint: StatusHudPlugin.start,
      summary: '顶栏紧凑状态条与可折叠交互面板，由声明式节点树绑定会话变量并支持点击写回。',
      replacesStWorkflow: '状态栏美化正则与前端状态面板脚本',
      configAlias: StatusHudPlugin.configAlias,
    ),
  ];
  for (final plugin in plugins) {
    plugin.manifest.validate();
  }
  return List.unmodifiable(plugins);
}

/// 三个原生卡插件；主目录接入示例：
/// `for (final p in nativeCardBuiltinPlugins) BuiltinNativePluginEntry(manifest: p.manifest,
/// entrypoint: p.entrypoint, summary: p.summary, replacesStWorkflow: p.replacesStWorkflow)`。
final List<NativeCardBuiltinPlugin> nativeCardBuiltinPlugins =
    buildNativeCardBuiltinPlugins();
