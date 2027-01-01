// 定义仅描述插件安装包的不可变清单，不包含脚本执行或会话资源映射。
import 'plugin_abi_v2.dart';
import 'plugin_capability.dart';
import 'plugin_package.dart';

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
           : normalizeContributions(contributions);

  static const maxSettings = 32;
  static final _settingKey = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');
  static const _reservedSettingKeys = {'__proto__', 'prototype', 'constructor'};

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

  List<PluginSettingField> get settings => settingsFields(contributions);

  static List<PluginSettingField> settingsFields(
    Map<String, Object?>? contributions,
  ) => PluginContributionManifest.fromJson(
    normalizeContributions(contributions ?? const {}),
  ).settingsSchema;

  static Map<String, Object?> normalizeContributions(
    Map<String, Object?> contributions,
  ) {
    if (!contributions.containsKey('settings')) {
      return Map.unmodifiable(_freezeJsonMap(contributions));
    }
    if (contributions.containsKey('settingsSchema')) {
      throw const PluginPackageException(
        'manifest',
        'settings 与 settingsSchema 不得同时声明',
      );
    }
    final rawSettings = contributions['settings'];
    if (rawSettings is! List || rawSettings.length > maxSettings) {
      throw const PluginPackageException(
        'manifest',
        'contributions.settings 必须是最多 32 项的数组',
      );
    }
    final fields = <PluginSettingField>[];
    final keys = <String>{};
    for (final rawField in rawSettings) {
      if (rawField is! Map<String, Object?> ||
          !const {
            'key',
            'label',
            'type',
            'default',
          }.every(rawField.containsKey) ||
          rawField.keys.any(
            (key) => !const {
              'key',
              'label',
              'type',
              'default',
              'options',
            }.contains(key),
          )) {
        throw const PluginPackageException('manifest', '插件设置项包含未知或缺失字段');
      }
      final key = rawField['key'];
      if (key is! String ||
          _settingKey.stringMatch(key) != key ||
          _reservedSettingKeys.contains(key) ||
          !keys.add(key)) {
        throw const PluginPackageException('manifest', '插件设置 key 无效或重复');
      }
      final type = switch (rawField['type']) {
        'boolean' => PluginSettingFieldType.toggle,
        'select' => PluginSettingFieldType.select,
        'slider' => PluginSettingFieldType.slider,
        'text' => PluginSettingFieldType.text,
        _ => throw PluginPackageException('manifest', '设置 $key 的类型无效'),
      };
      final label = rawField['label'];
      if (label is! String ||
          label.trim().isEmpty ||
          label.length > 120 ||
          label.runes.any((rune) => rune < 32 || rune == 127)) {
        throw PluginPackageException('manifest', '设置 $key 的标题无效');
      }
      final rawOptions = rawField['options'];
      if (rawField.containsKey('options') &&
          (type != PluginSettingFieldType.select ||
              rawOptions is! List ||
              rawOptions.any((option) => option is! String))) {
        throw PluginPackageException('manifest', '设置 $key 的 options 必须是下拉选项列表');
      }
      final field = PluginSettingField(
        key: key,
        label: label,
        type: type,
        defaultValue: rawField['default'],
        options: rawOptions is List ? rawOptions.cast<String>() : const [],
      );
      if (field.defaultValue == null) {
        throw PluginPackageException('manifest', '设置 $key 的默认值与类型不匹配');
      }
      field.validateSchema();
      fields.add(field);
    }
    return Map.unmodifiable(
      _freezeJsonMap({
        for (final entry in contributions.entries)
          if (entry.key != 'settings') entry.key: entry.value,
        'settingsSchema': [for (final field in fields) field.toJson()],
      }),
    );
  }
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
