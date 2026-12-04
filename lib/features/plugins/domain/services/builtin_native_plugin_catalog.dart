// 汇总内置原生插件的清单、发布标识、能力摘要与可信启动入口。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/features/mvu_plugin/mvu_native_plugin.dart';
import 'package:nyx/features/native_card_plugins/native_card_plugins.dart';
import 'package:nyx/features/phone_plugin/phone_native_plugin.dart';
import 'package:nyx/features/tavern_format_plugin/tavern_format_native_plugin.dart';
import 'package:nyx/features/tavern_helper_plugin/tavern_helper_native_plugin.dart';

import '../models/plugin_abi_v2.dart';
import '../models/plugin_package.dart';
import 'dynamic_story_events_native_plugin.dart';
import 'nyx_plugin_sdk.dart';

final class BuiltinNativePluginEntry {
  BuiltinNativePluginEntry({
    required this.manifest,
    required this.entrypoint,
    required this.summary,
    required this.replacesStWorkflow,
    this.defaultEnabled = true,
    this.cardSurface,
    this.cardProtocols = const {},
  }) : release = NyxPluginRelease(
         manifest: manifest,
         // 内置代码随应用发布；保持既有表格插件的版本标识约定。
         digest: sha256
             .convert(utf8.encode('nyx:${manifest.id}:${manifest.version}'))
             .toString(),
       ) {
    validate();
  }

  String get id => manifest.id;
  final PluginManifestV2 manifest;
  final NyxPluginRelease release;
  final NyxPluginEntrypoint entrypoint;
  final String summary;
  final String replacesStWorkflow;
  final bool defaultEnabled;

  /// 展示层提供的卡片视图工厂；领域目录只保存引用，不依赖 Flutter 类型。
  final Object? cardSurface;
  final Set<String> cardProtocols;

  void validate() {
    manifest.validate();
    for (final (value, limit) in [(summary, 240), (replacesStWorkflow, 160)]) {
      if (value.trim().isEmpty ||
          value != value.trim() ||
          value.length > limit ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
        throw const PluginPackageException('builtin_catalog', '内置插件摘要无效');
      }
    }
  }
}

/// 仅提供元数据和启动分发；读取目录不安装、授权或启动会话插件。
final class BuiltinNativePluginCatalog {
  BuiltinNativePluginCatalog({Iterable<BuiltinNativePluginEntry>? entries})
    : entries = List.unmodifiable(entries ?? _builtinEntries()) {
    for (final entry in this.entries) {
      entry.validate();
      if (_byId.containsKey(entry.id)) {
        throw PluginPackageException(
          'builtin_catalog',
          '内置插件 ID 重复：${entry.id}',
        );
      }
      _byId[entry.id] = entry;
    }
  }

  final List<BuiltinNativePluginEntry> entries;
  final _byId = <String, BuiltinNativePluginEntry>{};

  BuiltinNativePluginEntry? byId(String id) => _byId[id];

  Set<String> defaultEnabledIds() => {
    for (final entry in entries)
      if (entry.defaultEnabled) entry.id,
  };

  /// 只查找已登记的卡片展示实现；读取目录本身不启动插件或授予脚本权限。
  BuiltinNativePluginEntry? cardSurfaceFor(String protocol) {
    for (final entry in entries) {
      if (entry.cardSurface != null && entry.cardProtocols.contains(protocol)) {
        return entry;
      }
    }
    return null;
  }

  /// 由可信会话宿主显式交给运行时；工坊预览不调用此方法。
  List<NyxPluginRelease> buildReleases() =>
      List.unmodifiable(entries.map((entry) => entry.release));

  Future<void> startPlugin(
    NyxPluginRelease release,
    NyxPluginHostContext host,
  ) async {
    final entry = byId(release.manifest.id);
    if (entry == null ||
        release.digest != entry.release.digest ||
        jsonEncode(release.manifest.toJson()) !=
            jsonEncode(entry.manifest.toJson())) {
      throw const PluginPackageException('builtin_catalog', '内置插件发布标识不匹配');
    }
    await entry.entrypoint(release, host);
  }

  static List<BuiltinNativePluginEntry> _builtinEntries() => [
    BuiltinNativePluginEntry(
      manifest: DynamicStoryEventsNativePlugin.manifest(),
      entrypoint: DynamicStoryEventsNativePlugin.start,
      summary: '在关键回合独立推演剧情事件与分支转折，支持冷却与单轮提示注入。',
      replacesStWorkflow: 'JSR / TSE 动态事件推演与提示注入',
      defaultEnabled: false,
    ),
    BuiltinNativePluginEntry(
      manifest: PhoneNativePlugin.manifest(),
      entrypoint: PhoneNativePlugin.start,
      summary: '会话内的原生小手机：消息、联系人、动态与备忘，模型的结构化手机事件写入手机，手机聊天注入提示词。',
      replacesStWorkflow: '小手机 / 手机聊天类前端卡片',
    ),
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
      cardSurface: TavernHelperNativePlugin.cardSurface,
      cardProtocols: TavernHelperNativePlugin.cardSurface.protocols,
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
  ];
}
