// 严格编解码全局外观文档，以唯一版本序列迁移新增画布设置。
import 'dart:convert';

import '../../domain/models/appearance_defaults.dart';

abstract final class AppearanceDefaultsMapper {
  static const maxBytes = 4096;
  static const currentVersion = 1;
  static const _keys = {
    'version',
    'mode',
    'lightPreset',
    'darkPreset',
    'layout',
    'readingSize',
    'background',
    'backgroundDim',
    'backgroundBlur',
    'bubbleRadius',
    'bubbleBlur',
    'bubbleMaxWidth',
    'messageSpacing',
    'bubbleAlignment',
    'showAvatar',
    'showName',
    'lineHeight',
    'readingFont',
    'composerStyle',
    'glassDegradeOnLowPerf',
    'sendKey',
    'immersiveMode',
    'confirmBeforeSend',
    'confirmBeforeRegenerate',
    'confirmBeforeDelete',
    'smoothPriority',
    'characterExpressions',
  };

  static AppearanceDefaults decode(List<int> bytes) =>
      decodeSettings(bytes).defaults;

  static AppearanceSettings decodeSettings(List<int> bytes) {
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
    if (json is! Map<String, dynamic> || json['version'] != currentVersion) {
      throw const FormatException('外观文档版本或字段不符');
    }
    final AppearanceDefaults defaults = (
      mode: json.containsKey('mode')
          ? _choice(json['mode'], AppearanceMode.values)
          : AppearanceMode.system,
      lightPreset: json.containsKey('lightPreset')
          ? _choice(json['lightPreset'], LightPresetId.values)
          : LightPresetId.paperInk,
      darkPreset: json.containsKey('darkPreset')
          ? _choice(json['darkPreset'], DarkPresetId.values)
          : DarkPresetId.darkStar,
      layout: json.containsKey('layout')
          ? _choice(json['layout'], AppearanceLayout.values)
          : defaultAppearanceLayout,
      readingSize: json.containsKey('readingSize')
          ? _number(json['readingSize'], 12, 19)
          : 15.0,
      background: json.containsKey('background')
          ? _choice(json['background'], AppearanceBackground.values)
          : AppearanceBackground.plain,
      backgroundDim: json.containsKey('backgroundDim')
          ? _number(json['backgroundDim'], 0, 75)
          : 0.0,
      backgroundBlur: json.containsKey('backgroundBlur')
          ? _number(json['backgroundBlur'], 0, 20)
          : 0.0,
      bubbleRadius: json.containsKey('bubbleRadius')
          ? _number(json['bubbleRadius'], 4, 26)
          : defaultBubbleRadius,
      bubbleBlur: json.containsKey('bubbleBlur')
          ? _number(json['bubbleBlur'], 0, 24)
          : defaultBubbleBlur,
      bubbleMaxWidth: json['bubbleMaxWidth'] == null
          ? defaultBubbleMaxWidth
          : _number(json['bubbleMaxWidth'], minBubbleMaxWidth, maxBubbleMaxWidth),
      messageSpacing: json.containsKey('messageSpacing')
          ? _number(json['messageSpacing'], 0, 32)
          : defaultMessageSpacing,
      bubbleAlignment: json.containsKey('bubbleAlignment')
          ? _choice(json['bubbleAlignment'], BubbleAlignment.values)
          : defaultBubbleAlignment,
      showAvatar: json.containsKey('showAvatar')
          ? _boolean(json['showAvatar'])
          : defaultShowAvatar,
      showName: json.containsKey('showName')
          ? _boolean(json['showName'])
          : defaultShowName,
      lineHeight: json['lineHeight'] != null
          ? _number(json['lineHeight'], 1.35, 2.1)
          : null,
      readingFont: json.containsKey('readingFont')
          ? _choice(json['readingFont'], ReadingFont.values)
          : ReadingFont.system,
    );
    return (
      defaults: defaults,
      composer: json.containsKey('composerStyle') &&
              json.containsKey('glassDegradeOnLowPerf')
          ? (
              composerStyle: _choice(
                json['composerStyle'],
                ComposerStyle.values,
              ),
              glassDegradeOnLowPerf: _boolean(json['glassDegradeOnLowPerf']),
            )
          : defaultComposerAppearance,
      sendKey: json.containsKey('sendKey')
          ? _choice(json['sendKey'], ChatSendKey.values)
          : defaultChatSendKey,
      immersiveMode: json.containsKey('immersiveMode')
          ? _boolean(json['immersiveMode'])
          : defaultImmersiveMode,
      confirmations: json.containsKey('confirmBeforeSend') &&
              json.containsKey('confirmBeforeRegenerate') &&
              json.containsKey('confirmBeforeDelete')
          ? (
              confirmBeforeSend: _boolean(json['confirmBeforeSend']),
              confirmBeforeRegenerate: _boolean(
                json['confirmBeforeRegenerate'],
              ),
              confirmBeforeDelete: _boolean(json['confirmBeforeDelete']),
            )
          : defaultChatConfirmations,
      smoothPriority: json.containsKey('smoothPriority')
          ? _boolean(json['smoothPriority'])
          : defaultSmoothPriority,
      characterExpressions: json.containsKey('characterExpressions')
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
}
