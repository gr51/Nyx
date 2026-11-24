// 严格编解码第一版全局外观文档，拒绝未知版本、字段与不合法的值。
import 'dart:convert';

import '../../domain/models/appearance_defaults.dart';

abstract final class AppearanceDefaultsMapper {
  static const maxBytes = 4096;
  static const _keys = {
    'version',
    'mode',
    'lightPreset',
    'darkPreset',
    'layout',
    'readingSize',
  };

  static AppearanceDefaults decode(List<int> bytes) {
    if (bytes.length > maxBytes) throw const FormatException('外观文档过大');
    final seen = <String>{};
    final json = jsonDecode(
      utf8.decode(bytes),
      reviver: (key, value) {
        // 此版本是平面对象；也拒绝 JSON 解码通常会静默合并的重复键。
        if (key != null &&
            (key is! String || !_keys.contains(key) || !seen.add(key))) {
          throw const FormatException('未知或重复的外观字段');
        }
        return value;
      },
    );
    if (json is! Map<String, dynamic> ||
        json.length != _keys.length ||
        json['version'] is! int ||
        json['version'] != 1) {
      throw const FormatException('外观文档版本或字段不符');
    }
    return (
      mode: _choice(json['mode'], AppearanceMode.values),
      lightPreset: _choice(json['lightPreset'], LightPresetId.values),
      darkPreset: _choice(json['darkPreset'], DarkPresetId.values),
      layout: _choice(json['layout'], AppearanceLayout.values),
      readingSize: _size(json['readingSize']),
    );
  }

  static T _choice<T extends Enum>(Object? id, List<T> choices) {
    for (final choice in choices) {
      if (choice.name == id) return choice;
    }
    throw const FormatException('无效的外观标识');
  }

  static double _size(Object? size) {
    if (size is! num || !size.isFinite || size < 12 || size > 19) {
      throw const FormatException('阅读字号必须是 12 至 19 之间的有限数值');
    }
    return size.toDouble();
  }

  static List<int> encode(AppearanceDefaults value) => utf8.encode(
    jsonEncode({
      'version': 1,
      'mode': value.mode.name,
      'lightPreset': value.lightPreset.name,
      'darkPreset': value.darkPreset.name,
      'layout': value.layout.name,
      'readingSize': _size(value.readingSize),
    }),
  );
}
