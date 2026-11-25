// 严格编解码全局外观文档，以唯一版本序列迁移新增画布设置。
import 'dart:convert';

import '../../domain/models/appearance_defaults.dart';

abstract final class AppearanceDefaultsMapper {
  static const maxBytes = 4096;
  static const currentVersion = 2;
  static const _v1Keys = {
    'version',
    'mode',
    'lightPreset',
    'darkPreset',
    'layout',
    'readingSize',
  };
  static const _v2Keys = {
    ..._v1Keys,
    'background',
    'backgroundDim',
    'backgroundBlur',
  };
  static const _keys = _v2Keys;

  static AppearanceDefaults decode(List<int> bytes) {
    if (bytes.length > maxBytes) throw const FormatException('外观文档过大');
    final seen = <String>{};
    final json = jsonDecode(
      utf8.decode(bytes),
      reviver: (key, value) {
        if (key != null &&
            (key is! String || !_keys.contains(key) || !seen.add(key))) {
          throw const FormatException('未知或重复的外观字段');
        }
        return value;
      },
    );
    if (json is! Map<String, dynamic> || json['version'] is! int) {
      throw const FormatException('外观文档版本或字段不符');
    }
    final keys = switch (json['version']) {
      1 => _v1Keys,
      2 => _v2Keys,
      _ => throw const FormatException('外观文档版本不受支持'),
    };
    if (json.length != keys.length || !keys.containsAll(json.keys)) {
      throw const FormatException('外观文档字段不符');
    }
    final legacy = json['version'] == 1;
    return (
      mode: _choice(json['mode'], AppearanceMode.values),
      lightPreset: _choice(json['lightPreset'], LightPresetId.values),
      darkPreset: _choice(json['darkPreset'], DarkPresetId.values),
      layout: _choice(json['layout'], AppearanceLayout.values),
      readingSize: _number(json['readingSize'], 12, 19),
      background: legacy
          ? AppearanceBackground.plain
          : _choice(json['background'], AppearanceBackground.values),
      backgroundDim: legacy ? 0.0 : _number(json['backgroundDim'], 0, 75),
      backgroundBlur: legacy ? 0.0 : _number(json['backgroundBlur'], 0, 20),
    );
  }

  static T _choice<T extends Enum>(Object? id, List<T> choices) {
    for (final choice in choices) {
      if (choice.name == id) return choice;
    }
    throw const FormatException('无效的外观标识');
  }

  static double _number(Object? value, double min, double max) {
    if (value is! num || !value.isFinite || value < min || value > max) {
      throw const FormatException('外观数值超出范围');
    }
    return value.toDouble();
  }

  static List<int> encode(AppearanceDefaults value) => utf8.encode(
    jsonEncode({
      'version': currentVersion,
      'mode': value.mode.name,
      'lightPreset': value.lightPreset.name,
      'darkPreset': value.darkPreset.name,
      'layout': value.layout.name,
      'readingSize': _number(value.readingSize, 12, 19),
      'background': value.background.name,
      'backgroundDim': _number(value.backgroundDim, 0, 75),
      'backgroundBlur': _number(value.backgroundBlur, 0, 20),
    }),
  );
}
