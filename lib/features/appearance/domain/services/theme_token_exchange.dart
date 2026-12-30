// 提供纯外观主题令牌模型及其与会话消息数据完全隔离的严格 JSON 导入导出服务。
import 'dart:convert';

import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

export 'package:nyx/features/appearance/domain/models/appearance_defaults.dart'
    show ComposerStyle;

final class NyxThemeTokens {
  const NyxThemeTokens({
    required this.mode,
    required this.lightPreset,
    required this.darkPreset,
    required this.layout,
    required this.readingSize,
    required this.lineHeight,
    required this.readingFont,
    required this.background,
    required this.backgroundDim,
    required this.backgroundBlur,
    required this.bubbleRadius,
    required this.bubbleBlur,
    required this.bubbleMaxWidth,
    required this.messageSpacing,
    required this.bubbleAlignment,
    required this.showAvatar,
    required this.showName,
    required this.composerStyle,
    required this.glassDegradeOnLowPerf,
  });

  factory NyxThemeTokens.fromAppearanceDefaults(
    AppearanceDefaults defaults, {
    ComposerStyle composerStyle = defaultComposerStyle,
    bool glassDegradeOnLowPerf = defaultGlassDegradeOnLowPerf,
  }) => NyxThemeTokens(
    mode: defaults.mode,
    lightPreset: defaults.lightPreset,
    darkPreset: defaults.darkPreset,
    layout: defaults.layout,
    readingSize: defaults.readingSize,
    lineHeight: defaults.lineHeight,
    readingFont: defaults.readingFont,
    background: defaults.background,
    backgroundDim: defaults.backgroundDim,
    backgroundBlur: defaults.backgroundBlur,
    bubbleRadius: defaults.bubbleRadius,
    bubbleBlur: defaults.bubbleBlur,
    bubbleMaxWidth: defaults.bubbleMaxWidth,
    messageSpacing: defaults.messageSpacing,
    bubbleAlignment: defaults.bubbleAlignment,
    showAvatar: defaults.showAvatar,
    showName: defaults.showName,
    composerStyle: composerStyle,
    glassDegradeOnLowPerf: glassDegradeOnLowPerf,
  );

  factory NyxThemeTokens.fromAppearanceSettings(AppearanceSettings settings) =>
      NyxThemeTokens.fromAppearanceDefaults(
        settings.defaults,
        composerStyle: settings.composer.composerStyle,
        glassDegradeOnLowPerf: settings.composer.glassDegradeOnLowPerf,
      );

  final AppearanceMode mode;
  final LightPresetId lightPreset;
  final DarkPresetId darkPreset;
  final AppearanceLayout layout;
  final double readingSize;
  final double? lineHeight;
  final ReadingFont readingFont;
  final AppearanceBackground background;
  final double backgroundDim;
  final double backgroundBlur;
  final double bubbleRadius;
  final double bubbleBlur;
  final double bubbleMaxWidth;
  final double messageSpacing;
  final BubbleAlignment bubbleAlignment;
  final bool showAvatar;
  final bool showName;
  final ComposerStyle composerStyle;
  final bool glassDegradeOnLowPerf;

  AppearanceDefaults toAppearanceDefaults() => (
    mode: mode,
    lightPreset: lightPreset,
    darkPreset: darkPreset,
    layout: layout,
    readingSize: readingSize,
    background: background,
    backgroundDim: backgroundDim,
    backgroundBlur: backgroundBlur,
    bubbleRadius: bubbleRadius,
    bubbleBlur: bubbleBlur,
    bubbleMaxWidth: bubbleMaxWidth,
    messageSpacing: messageSpacing,
    bubbleAlignment: bubbleAlignment,
    showAvatar: showAvatar,
    showName: showName,
    lineHeight: lineHeight,
    readingFont: readingFont,
  );

  AppearanceSettings toAppearanceSettings() => (
    defaults: toAppearanceDefaults(),
    composer: (
      composerStyle: composerStyle,
      glassDegradeOnLowPerf: glassDegradeOnLowPerf,
    ),
    sendKey: defaultChatSendKey,
    immersiveMode: defaultImmersiveMode,
    confirmations: defaultChatConfirmations,
    smoothPriority: defaultSmoothPriority,
    characterExpressions: defaultCharacterExpressions,
  );

  NyxThemeTokens clamped() => NyxThemeTokens(
    mode: mode,
    lightPreset: lightPreset,
    darkPreset: darkPreset,
    layout: layout,
    readingSize: _clampFinite(readingSize, 12, 19, 'readingSize'),
    lineHeight: lineHeight == null
        ? null
        : _clampFinite(lineHeight!, 1.35, 2.1, 'lineHeight'),
    readingFont: readingFont,
    background: background,
    backgroundDim: _clampFinite(backgroundDim, 0, 75, 'backgroundDim'),
    backgroundBlur: _clampFinite(backgroundBlur, 0, 20, 'backgroundBlur'),
    bubbleRadius: _clampFinite(bubbleRadius, 4, 26, 'bubbleRadius'),
    bubbleBlur: _clampFinite(bubbleBlur, 0, 24, 'bubbleBlur'),
    bubbleMaxWidth: _clampFinite(
      bubbleMaxWidth,
      minBubbleMaxWidth,
      maxBubbleMaxWidth,
      'bubbleMaxWidth',
    ),
    messageSpacing: _clampFinite(messageSpacing, 0, 32, 'messageSpacing'),
    bubbleAlignment: bubbleAlignment,
    showAvatar: showAvatar,
    showName: showName,
    composerStyle: composerStyle,
    glassDegradeOnLowPerf: glassDegradeOnLowPerf,
  );

  static double _clampFinite(
    double value,
    double min,
    double max,
    String field,
  ) {
    if (!value.isFinite) {
      throw FormatException('$field 必须为有限数字');
    }
    return value.clamp(min, max).toDouble();
  }

  @override
  bool operator ==(Object other) =>
      other is NyxThemeTokens &&
      other.mode == mode &&
      other.lightPreset == lightPreset &&
      other.darkPreset == darkPreset &&
      other.layout == layout &&
      other.readingSize == readingSize &&
      other.lineHeight == lineHeight &&
      other.readingFont == readingFont &&
      other.background == background &&
      other.backgroundDim == backgroundDim &&
      other.backgroundBlur == backgroundBlur &&
      other.bubbleRadius == bubbleRadius &&
      other.bubbleBlur == bubbleBlur &&
      other.bubbleMaxWidth == bubbleMaxWidth &&
      other.messageSpacing == messageSpacing &&
      other.bubbleAlignment == bubbleAlignment &&
      other.showAvatar == showAvatar &&
      other.showName == showName &&
      other.composerStyle == composerStyle &&
      other.glassDegradeOnLowPerf == glassDegradeOnLowPerf;

  @override
  int get hashCode => Object.hashAll([
    mode,
    lightPreset,
    darkPreset,
    layout,
    readingSize,
    lineHeight,
    readingFont,
    background,
    backgroundDim,
    backgroundBlur,
    bubbleRadius,
    bubbleBlur,
    bubbleMaxWidth,
    messageSpacing,
    bubbleAlignment,
    showAvatar,
    showName,
    composerStyle,
    glassDegradeOnLowPerf,
  ]);
}

abstract final class ThemeTokenExchange {
  static const schemaId = 'nyx.theme.tokens';
  static const currentVersion = 1;
  static const maxBytes = 8192;

  static const _expectedKeys = {
    'schema',
    'version',
    'mode',
    'lightPreset',
    'darkPreset',
    'layout',
    'readingSize',
    'lineHeight',
    'readingFont',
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
    'composerStyle',
    'glassDegradeOnLowPerf',
  };

  /// 导出主题令牌为严格 JSON 字符串，不包含任何会话或消息数据。
  static String encode(NyxThemeTokens tokens) {
    final normalized = tokens.clamped();
    return jsonEncode({
      'schema': schemaId,
      'version': currentVersion,
      'mode': normalized.mode.name,
      'lightPreset': normalized.lightPreset.name,
      'darkPreset': normalized.darkPreset.name,
      'layout': normalized.layout.name,
      'readingSize': normalized.readingSize,
      'lineHeight': normalized.lineHeight,
      'readingFont': normalized.readingFont.name,
      'background': normalized.background.name,
      'backgroundDim': normalized.backgroundDim,
      'backgroundBlur': normalized.backgroundBlur,
      'bubbleRadius': normalized.bubbleRadius,
      'bubbleBlur': normalized.bubbleBlur,
      'bubbleMaxWidth': normalized.bubbleMaxWidth,
      'messageSpacing': normalized.messageSpacing,
      'bubbleAlignment': normalized.bubbleAlignment.name,
      'showAvatar': normalized.showAvatar,
      'showName': normalized.showName,
      'composerStyle': normalized.composerStyle.name,
      'glassDegradeOnLowPerf': normalized.glassDegradeOnLowPerf,
    });
  }

  static List<int> encodeBytes(NyxThemeTokens tokens) =>
      utf8.encode(encode(tokens));

  static NyxThemeTokens decodeBytes(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw const FormatException('主题令牌文档超出大小限制');
    }
    return decode(utf8.decode(bytes));
  }

  /// 严格校验主题令牌结构并自动钳制越界有限数值，拒绝未知或会话数据字段。
  static NyxThemeTokens decode(String jsonSource) {
    final bytesLength = utf8.encode(jsonSource).length;
    if (bytesLength > maxBytes) {
      throw const FormatException('主题令牌文档超出大小限制');
    }

    final seenKeys = <String>{};
    final decoded = jsonDecode(
      jsonSource,
      reviver: (key, value) {
        if (key != null) {
          if (key is! String ||
              !_expectedKeys.contains(key) ||
              !seenKeys.add(key)) {
            throw const FormatException('主题令牌包含未知或重复字段');
          }
        }
        return value;
      },
    );

    if (decoded is! Map<String, Object?>) {
      throw const FormatException('主题令牌根节点必须为 JSON 对象');
    }
    if (decoded['schema'] != schemaId) {
      throw const FormatException('主题令牌 schema 不匹配');
    }
    if (decoded['version'] != currentVersion) {
      throw const FormatException('主题令牌版本不受支持');
    }
    if (decoded.length != _expectedKeys.length ||
        !_expectedKeys.containsAll(decoded.keys)) {
      throw const FormatException('主题令牌缺少必需字段');
    }

    return NyxThemeTokens(
      mode: _enumValue(decoded['mode'], AppearanceMode.values, 'mode'),
      lightPreset: _enumValue(
        decoded['lightPreset'],
        LightPresetId.values,
        'lightPreset',
      ),
      darkPreset: _enumValue(
        decoded['darkPreset'],
        DarkPresetId.values,
        'darkPreset',
      ),
      layout: _enumValue(decoded['layout'], AppearanceLayout.values, 'layout'),
      readingSize: _clampedNum(decoded['readingSize'], 12, 19, 'readingSize'),
      lineHeight: decoded['lineHeight'] == null
          ? null
          : _clampedNum(decoded['lineHeight'], 1.35, 2.1, 'lineHeight'),
      readingFont: _enumValue(
        decoded['readingFont'],
        ReadingFont.values,
        'readingFont',
      ),
      background: _enumValue(
        decoded['background'],
        AppearanceBackground.values,
        'background',
      ),
      backgroundDim: _clampedNum(
        decoded['backgroundDim'],
        0,
        75,
        'backgroundDim',
      ),
      backgroundBlur: _clampedNum(
        decoded['backgroundBlur'],
        0,
        20,
        'backgroundBlur',
      ),
      bubbleRadius: _clampedNum(decoded['bubbleRadius'], 4, 26, 'bubbleRadius'),
      bubbleBlur: _clampedNum(decoded['bubbleBlur'], 0, 24, 'bubbleBlur'),
      bubbleMaxWidth: _clampedNum(
        decoded['bubbleMaxWidth'],
        minBubbleMaxWidth,
        maxBubbleMaxWidth,
        'bubbleMaxWidth',
      ),
      messageSpacing: _clampedNum(
        decoded['messageSpacing'],
        0,
        32,
        'messageSpacing',
      ),
      bubbleAlignment: _enumValue(
        decoded['bubbleAlignment'],
        BubbleAlignment.values,
        'bubbleAlignment',
      ),
      showAvatar: _boolValue(decoded['showAvatar'], 'showAvatar'),
      showName: _boolValue(decoded['showName'], 'showName'),
      composerStyle: _enumValue(
        decoded['composerStyle'],
        ComposerStyle.values,
        'composerStyle',
      ),
      glassDegradeOnLowPerf: _boolValue(
        decoded['glassDegradeOnLowPerf'],
        'glassDegradeOnLowPerf',
      ),
    );
  }

  static T _enumValue<T extends Enum>(
    Object? raw,
    List<T> values,
    String field,
  ) {
    if (raw is String) {
      for (final item in values) {
        if (item.name == raw) return item;
      }
    }
    throw FormatException('$field 枚举值无效');
  }

  static bool _boolValue(Object? raw, String field) {
    if (raw is! bool) {
      throw FormatException('$field 必须为布尔值');
    }
    return raw;
  }

  static double _clampedNum(Object? raw, double min, double max, String field) {
    if (raw is! num || !raw.isFinite) {
      throw FormatException('$field 必须为有限数字');
    }
    return raw.toDouble().clamp(min, max).toDouble();
  }
}
