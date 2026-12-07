// 定义仅描述插件安装包的不可变清单，不包含脚本执行或会话资源映射。
import 'plugin_capability.dart';

final class PluginManifest {
  PluginManifest({
    required this.schemaVersion,
    required this.abiVersion,
    required this.id,
    required this.name,
    required this.version,
    required this.entry,
    this.minAppVersion,
    Iterable<String> css = const [],
    Iterable<String> assets = const [],
    Iterable<PluginCapability> capabilities = const [],
    Map<String, Object?>? contributions,
  }) : css = List.unmodifiable(css),
       assets = List.unmodifiable(assets),
       capabilities = Set.unmodifiable(capabilities),
       contributions = contributions == null
           ? null
           : Map.unmodifiable(_freezeJsonMap(contributions));

  final int schemaVersion;
  final int abiVersion;
  final String id;
  final String name;
  final String version;
  final String entry;
  final String? minAppVersion;
  final List<String> css;
  final List<String> assets;
  final Set<PluginCapability> capabilities;
  final Map<String, Object?>? contributions;

  String? get applicationImportEntry =>
      contributions?['applicationImportEntry'] as String?;

  bool get sessionAutoStart => contributions?['sessionAutoStart'] == true;
}

Map<String, Object?> _freezeJsonMap(Map<String, Object?> value) => {
  for (final entry in value.entries) entry.key: _freezeJsonValue(entry.value),
};

Object? _freezeJsonValue(Object? value) => switch (value) {
  Map<String, Object?> map => Map.unmodifiable(_freezeJsonMap(map)),
  List<Object?> list => List.unmodifiable(list.map(_freezeJsonValue)),
  null || bool() || num() || String() => value,
  _ => throw ArgumentError.value(
    value,
    'contributions',
    'Value is not JSON-safe',
  ),
};
