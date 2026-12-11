// 严格编解码全局外观文档，以唯一版本序列迁移新增画布设置。
import 'dart:convert';

import '../../domain/models/appearance_defaults.dart';

abstract final class AppearanceDefaultsMapper {
  static const maxBytes = 4096;
  // 旧接口仍可编写不包含输入区设置的第四版文档。
  static const currentVersion = 4;
  static const currentSettingsVersion = 9;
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
  static const _v5Keys = {..._v4Keys, 'composerStyle', 'glassDegradeOnLowPerf'};
  static const _v6Keys = {..._v5Keys, 'sendKey'};
  static const _v7Keys = {
    ..._v6Keys,
    'immersiveMode',
    'confirmBeforeSend',
    'confirmBeforeRegenerate',
    'confirmBeforeDelete',
    'smoothPriority',
  };

  static const _v8Keys = {..._v7Keys, 'characterExpressions'};

  static AppearanceDefaults decode(List<int> bytes) =>
      decodeSettings(bytes).defaults;

  static AppearanceSettings decodeSettings(List<int> bytes) {
    if (bytes.length > maxBytes) throw const FormatException('外观文档过大');
    final seen = <String>{};
    final json = jsonDecode(
      utf8.decode(bytes),
      reviver: (key, value) {
        if (key != null &&
            (key is! String || !_v8Keys.contains(key) || !seen.add(key))) {
          throw const FormatException('未知或重复的外观字段');
        }
        return value;
      },
    );
    if (json is! Map<String, dynamic> || json['version'] is! int) {
      throw const FormatException('外观文档版本或字段不符');
    }
    final version = json['version'] as int;
    final keys = switch (version) {
      1 => _v1Keys,
      2 => _v2Keys,
      3 => _v3Keys,
      4 => _v4Keys,
      5 => _v5Keys,
      6 => _v6Keys,
      7 => _v7Keys,
      8 || currentSettingsVersion => _v8Keys,
      _ => throw const FormatException('外观文档版本不受支持'),
    };
    if (json.length != keys.length || !keys.containsAll(json.keys)) {
      throw const FormatException('外观文档字段不符');
    }
    final legacy = version == 1;
    final legacyBubble = version < 3;
    final AppearanceDefaults defaults = (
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
      bubbleMaxWidth: _decodeBubbleMaxWidth(
        version: version,
        legacyBubble: legacyBubble,
        raw: json['bubbleMaxWidth'],
      ),
      messageSpacing: legacyBubble
          ? 12.0
          : _number(json['messageSpacing'], 0, 32),
      bubbleAlignment: legacyBubble
          ? BubbleAlignment.bySpeaker
          : _choice(json['bubbleAlignment'], BubbleAlignment.values),
      showAvatar: legacyBubble ? false : _boolean(json['showAvatar']),
      showName: legacyBubble ? true : _boolean(json['showName']),
      lineHeight: version >= 4 && json['lineHeight'] != null
          ? _number(json['lineHeight'], 1.35, 2.1)
          : null,
      readingFont: version >= 4
          ? _choice(json['readingFont'], ReadingFont.values)
          : ReadingFont.system,
    );
    return (
      defaults: defaults,
      composer: version >= 5
          ? (
              composerStyle: _choice(
                json['composerStyle'],
                ComposerStyle.values,
              ),
              glassDegradeOnLowPerf: _boolean(json['glassDegradeOnLowPerf']),
            )
          : defaultComposerAppearance,
      sendKey: version >= 6
          ? _choice(json['sendKey'], ChatSendKey.values)
          : defaultChatSendKey,
      immersiveMode: version >= 7
          ? _boolean(json['immersiveMode'])
          : defaultImmersiveMode,
      confirmations: version >= 7
          ? (
              confirmBeforeSend: _boolean(json['confirmBeforeSend']),
              confirmBeforeRegenerate: _boolean(
                json['confirmBeforeRegenerate'],
              ),
              confirmBeforeDelete: _boolean(json['confirmBeforeDelete']),
            )
          : defaultChatConfirmations,
      smoothPriority: version >= 7
          ? _boolean(json['smoothPriority'])
          : defaultSmoothPriority,
      characterExpressions: version >= 8
          ? _boolean(json['characterExpressions'])
          : defaultCharacterExpressions,
    );
  }

  static T _choice<T extends Enum>(Object? id, List<T> choices) {
    for (final choice in choices) {
      if (choice.name == id) return choice;
    }
    throw const FormatException('无效的外观标识');
  }

  static bool _boolean(Object? value) {
    if (value is! bool) throw const FormatException('外观开关无效');
    return value;
  }

  static double _number(Object? value, double min, double max) {
    if (value is! num || !value.isFinite || value < min || value > max) {
      throw const FormatException('外观数值超出范围');
    }
    return value.toDouble();
  }

  static List<int> encode(AppearanceDefaults value) => _encode(value);

  static List<int> encodeSettings(AppearanceSettings settings) => _encode(
    settings.defaults,
    composer: settings.composer,
    sendKey: settings.sendKey,
    immersiveMode: settings.immersiveMode,
    confirmations: settings.confirmations,
    smoothPriority: settings.smoothPriority,
    characterExpressions: settings.characterExpressions,
  );

  static List<int> _encode(
    AppearanceDefaults value, {
    ComposerAppearance? composer,
    ChatSendKey sendKey = defaultChatSendKey,
    bool immersiveMode = defaultImmersiveMode,
    ChatConfirmationSettings confirmations = defaultChatConfirmations,
    bool smoothPriority = defaultSmoothPriority,
    bool characterExpressions = defaultCharacterExpressions,
  }) => utf8.encode(
    jsonEncode({
      'version': composer == null ? currentVersion : currentSettingsVersion,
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
      'bubbleMaxWidth': _number(
        value.bubbleMaxWidth,
        minBubbleMaxWidth,
        maxBubbleMaxWidth,
      ),
      'messageSpacing': _number(value.messageSpacing, 0, 32),
      'bubbleAlignment': value.bubbleAlignment.name,
      'showAvatar': value.showAvatar,
      'showName': value.showName,
      'lineHeight': value.lineHeight == null
          ? null
          : _number(value.lineHeight, 1.35, 2.1),
      'readingFont': value.readingFont.name,
      if (composer != null) ...{
        'composerStyle': composer.composerStyle.name,
        'glassDegradeOnLowPerf': composer.glassDegradeOnLowPerf,
        'sendKey': sendKey.name,
        'immersiveMode': immersiveMode,
        'confirmBeforeSend': confirmations.confirmBeforeSend,
        'confirmBeforeRegenerate': confirmations.confirmBeforeRegenerate,
        'confirmBeforeDelete': confirmations.confirmBeforeDelete,
        'smoothPriority': smoothPriority,
        'characterExpressions': characterExpressions,
      },
    }),
  );

  static double _decodeBubbleMaxWidth({
    required int version,
    required bool legacyBubble,
    required Object? raw,
  }) {
    if (legacyBubble) return defaultBubbleMaxWidth;
    final parsed = _number(raw, minBubbleMaxWidth, maxBubbleMaxWidth);
    // 旧版本（<= 8）将默认值固定为 310/380 像素，升级为默认自适应屏宽，用户手动设置的其他宽度保持不变。
    if (version <= 8 && (parsed == 310.0 || parsed == 380.0)) {
      return defaultBubbleMaxWidth;
    }
    return parsed;
  }
}
