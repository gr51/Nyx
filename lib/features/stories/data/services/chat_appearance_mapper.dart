// 严格编解码快照中的可空会话外观，不填充运行时的全局默认值。
import '../../domain/models/chat_appearance_overrides.dart';

import 'package:nyx/features/appearance/data/services/background_image_mapper.dart';

import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

abstract final class ChatAppearanceMapper {
  static const _keys = {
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
    'backgroundImage',
    'composerStyle',
    'glassDegradeOnLowPerf',
  };

  static Map<String, Object?>? encode(ChatAppearanceOverrides? overrides) {
    if (overrides == null) return null;
    return {
      if (overrides.mode != null) 'mode': overrides.mode!.name,
      if (overrides.lightPreset != null)
        'lightPreset': overrides.lightPreset!.name,
      if (overrides.darkPreset != null)
        'darkPreset': overrides.darkPreset!.name,
      if (overrides.layout != null) 'layout': overrides.layout!.name,
      if (overrides.readingSize != null) 'readingSize': overrides.readingSize,
      if (overrides.background != null)
        'background': overrides.background!.name,
      if (overrides.backgroundDim != null)
        'backgroundDim': overrides.backgroundDim,
      if (overrides.backgroundBlur != null)
        'backgroundBlur': overrides.backgroundBlur,
      if (overrides.bubbleRadius != null)
        'bubbleRadius': overrides.bubbleRadius,
      if (overrides.bubbleBlur != null) 'bubbleBlur': overrides.bubbleBlur,
      if (overrides.bubbleMaxWidth != null)
        'bubbleMaxWidth': overrides.bubbleMaxWidth,
      if (overrides.messageSpacing != null)
        'messageSpacing': overrides.messageSpacing,
      if (overrides.bubbleAlignment != null)
        'bubbleAlignment': overrides.bubbleAlignment!.name,
      if (overrides.showAvatar != null) 'showAvatar': overrides.showAvatar,
      if (overrides.showName != null) 'showName': overrides.showName,
      if (overrides.lineHeight != null) 'lineHeight': overrides.lineHeight,
      if (overrides.readingFont != null)
        'readingFont': overrides.readingFont!.name,
      if (overrides.backgroundImage != null)
        'backgroundImage': BackgroundImageMapper.encodeSelection(
          overrides.backgroundImage!,
        ),
      if (overrides.composerStyle != null)
        'composerStyle': overrides.composerStyle!.name,
      if (overrides.glassDegradeOnLowPerf != null)
        'glassDegradeOnLowPerf': overrides.glassDegradeOnLowPerf,
    };
  }

  static ChatAppearanceOverrides? read(Object? value) {
    if (value == null) return null;
    if (value is! Map ||
        value.length > _keys.length ||
        value.keys.any((key) => key is! String || !_keys.contains(key))) {
      throw const FormatException('会话外观必须是仅含已知字段的对象');
    }
    final size = value['readingSize'];
    final dim = value['backgroundDim'];
    final blur = value['backgroundBlur'];
    if (dim != null && (dim is! num || !isValidBackgroundDim(dim))) {
      throw const FormatException('背景暗化无效');
    }
    if (blur != null && (blur is! num || !isValidBackgroundBlur(blur))) {
      throw const FormatException('背景模糊无效');
    }
    if (size != null &&
        (size is! num || !ChatAppearanceOverrides.isValidReadingSize(size))) {
      throw const FormatException('readingSize 必须是 12 到 19 之间的有限数值');
    }
    return ChatAppearanceOverrides(
      mode: _readEnum(value, 'mode', ChatAppearanceMode.values),
      lightPreset: _readEnum(value, 'lightPreset', ChatLightPreset.values),
      darkPreset: _readEnum(value, 'darkPreset', ChatDarkPreset.values),
      layout: _readEnum(value, 'layout', ChatAppearanceLayout.values),
      readingSize: (size as num?)?.toDouble(),
      background: _readEnum(value, 'background', AppearanceBackground.values),
      backgroundDim: (dim as num?)?.toDouble(),
      backgroundBlur: (blur as num?)?.toDouble(),
      bubbleRadius: _number(value['bubbleRadius'], 4, 26),
      bubbleBlur: _number(value['bubbleBlur'], 0, 24),
      bubbleMaxWidth: _number(
        value['bubbleMaxWidth'],
        minBubbleMaxWidth,
        maxBubbleMaxWidth,
      ),
      messageSpacing: _number(value['messageSpacing'], 0, 32),
      bubbleAlignment: _readEnum(
        value,
        'bubbleAlignment',
        BubbleAlignment.values,
      ),
      showAvatar: _boolean(value['showAvatar']),
      showName: _boolean(value['showName']),
      lineHeight: _number(value['lineHeight'], 1.35, 2.1),
      readingFont: _readEnum(value, 'readingFont', ReadingFont.values),
      backgroundImage: value['backgroundImage'] == null
          ? null
          : BackgroundImageMapper.readSelection(value['backgroundImage']),
      composerStyle: _readEnum(value, 'composerStyle', ComposerStyle.values),
      glassDegradeOnLowPerf: _boolean(value['glassDegradeOnLowPerf']),
    );
  }

  static double? _number(Object? value, double min, double max) {
    if (value == null) return null;
    if (value is! num || !value.isFinite || value < min || value > max) {
      throw const FormatException('气泡数值无效');
    }
    return value.toDouble();
  }

  static bool? _boolean(Object? value) {
    if (value == null) return null;
    if (value is! bool) throw const FormatException('会话外观开关无效');
    return value;
  }

  static T? _readEnum<T extends Enum>(Map map, String key, List<T> choices) {
    final value = map[key];
    if (value == null) return null;
    if (value is String) {
      for (final choice in choices) {
        if (choice.name == value) return choice;
      }
    }
    throw FormatException('无效的会话外观字段：$key');
  }
}
