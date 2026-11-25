// 严格编解码全局外观文档，以唯一版本序列迁移新增画布设置。
import 'dart:convert';

import '../../domain/models/appearance_defaults.dart';

abstract final class AppearanceDefaultsMapper {
  static const maxBytes = 4096;
  static const currentVersion = 4;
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
  static const _v3Keys = {
    ..._v2Keys,
    'bubbleRadius',
    'bubbleBlur',
    'bubbleMaxWidth',
    'messageSpacing',
    'bubbleAlignment',
    'showAvatar',
    'showName',
  };
  static const _v4Keys = {..._v3Keys, 'lineHeight', 'readingFont'};
  static const _keys = _v4Keys;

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
      3 => _v3Keys,
      4 => _v4Keys,
      _ => throw const FormatException('外观文档版本不受支持'),
    };
    if (json.length != keys.length || !keys.containsAll(json.keys)) {
      throw const FormatException('外观文档字段不符');
    }
    final legacy = json['version'] == 1;
    final legacyBubble = (json['version'] as int) < 3;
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
      bubbleRadius: legacyBubble ? 18.0 : _number(json['bubbleRadius'], 4, 26),
      bubbleBlur: legacyBubble ? 0.0 : _number(json['bubbleBlur'], 0, 24),
      bubbleMaxWidth: legacyBubble
          ? 310.0
          : _number(json['bubbleMaxWidth'], 160, 420),
      messageSpacing: legacyBubble
          ? 12.0
          : _number(json['messageSpacing'], 0, 32),
      bubbleAlignment: legacyBubble
          ? BubbleAlignment.bySpeaker
          : _choice(json['bubbleAlignment'], BubbleAlignment.values),
      showAvatar: legacyBubble ? false : _boolean(json['showAvatar']),
      showName: legacyBubble ? true : _boolean(json['showName']),
      lineHeight: json['version'] == 4 && json['lineHeight'] != null
          ? _number(json['lineHeight'], 1.35, 2.1)
          : null,
      readingFont: json['version'] == 4
          ? _choice(json['readingFont'], ReadingFont.values)
          : ReadingFont.system,
    );
  }

  static T _choice<T extends Enum>(Object? id, List<T> choices) {
    for (final choice in choices) {
      if (choice.name == id) return choice;
    }
    throw const FormatException('无效的外观标识');
  }

  static bool _boolean(Object? value) {
    if (value is! bool) throw const FormatException('气泡开关无效');
    return value;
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
      'bubbleRadius': _number(value.bubbleRadius, 4, 26),
      'bubbleBlur': _number(value.bubbleBlur, 0, 24),
      'bubbleMaxWidth': _number(value.bubbleMaxWidth, 160, 420),
      'messageSpacing': _number(value.messageSpacing, 0, 32),
      'bubbleAlignment': value.bubbleAlignment.name,
      'showAvatar': value.showAvatar,
      'showName': value.showName,
      'lineHeight': value.lineHeight == null
          ? null
          : _number(value.lineHeight, 1.35, 2.1),
      'readingFont': value.readingFont.name,
    }),
  );
}
