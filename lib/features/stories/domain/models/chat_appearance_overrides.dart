// 定义会话独有的外观选择；未设置的字段始终继承全局值。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';

enum ChatAppearanceMode { system, light, dark }

enum ChatLightPreset { paperInk, parchment }

enum ChatDarkPreset { darkStar, indigoMist }

enum ChatAppearanceLayout { bubble, novel, galgame }

enum ChatAppearanceField {
  mode,
  lightPreset,
  darkPreset,
  layout,
  readingSize,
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
  lineHeight,
  readingFont,
  backgroundImage,
  composerStyle,
  glassDegradeOnLowPerf,
}

final class ChatAppearanceOverrides {
  ChatAppearanceOverrides({
    this.mode,
    this.lightPreset,
    this.darkPreset,
    this.layout,
    this.readingSize,
    this.background,
    this.backgroundDim,
    this.backgroundBlur,
    this.bubbleRadius,
    this.bubbleBlur,
    this.bubbleMaxWidth,
    this.messageSpacing,
    this.bubbleAlignment,
    this.showAvatar,
    this.showName,
    this.lineHeight,
    this.readingFont,
    this.backgroundImage,
    this.composerStyle,
    this.glassDegradeOnLowPerf,
  }) {
    if (backgroundDim != null && !isValidBackgroundDim(backgroundDim!)) {
      throw RangeError.range(backgroundDim!, 0, 75, 'backgroundDim');
    }
    if (backgroundBlur != null && !isValidBackgroundBlur(backgroundBlur!)) {
      throw RangeError.range(backgroundBlur!, 0, 20, 'backgroundBlur');
    }
    if (bubbleRadius != null &&
        (!bubbleRadius!.isFinite || bubbleRadius! < 4 || bubbleRadius! > 26)) {
      throw RangeError.range(bubbleRadius!, 4, 26, 'bubbleRadius');
    }
    if (bubbleBlur != null &&
        (!bubbleBlur!.isFinite || bubbleBlur! < 0 || bubbleBlur! > 24)) {
      throw RangeError.range(bubbleBlur!, 0, 24, 'bubbleBlur');
    }
    if (bubbleMaxWidth != null &&
        (!bubbleMaxWidth!.isFinite ||
            bubbleMaxWidth! < minBubbleMaxWidth ||
            bubbleMaxWidth! > maxBubbleMaxWidth)) {
      throw RangeError.range(
        bubbleMaxWidth!,
        minBubbleMaxWidth.toInt(),
        maxBubbleMaxWidth.toInt(),
        'bubbleMaxWidth',
      );
    }
    if (messageSpacing != null &&
        (!messageSpacing!.isFinite ||
            messageSpacing! < 0 ||
            messageSpacing! > 32)) {
      throw RangeError.range(messageSpacing!, 0, 32, 'messageSpacing');
    }
    if (lineHeight != null &&
        (!lineHeight!.isFinite || lineHeight! < 1.35 || lineHeight! > 2.1)) {
      throw RangeError.value(lineHeight!, 'lineHeight', '必须在 1.35 至 2.1 之间');
    }
    final size = readingSize;
    if (size != null && !isValidReadingSize(size)) {
      throw RangeError.range(
        size,
        minReadingSize,
        maxReadingSize,
        'readingSize',
      );
    }
  }

  const ChatAppearanceOverrides.empty()
    : mode = null,
      lightPreset = null,
      darkPreset = null,
      layout = null,
      readingSize = null,
      background = null,
      backgroundDim = null,
      backgroundBlur = null,
      bubbleRadius = null,
      bubbleBlur = null,
      bubbleMaxWidth = null,
      messageSpacing = null,
      bubbleAlignment = null,
      showAvatar = null,
      showName = null,
      lineHeight = null,
      readingFont = null,
      backgroundImage = null,
      composerStyle = null,
      glassDegradeOnLowPerf = null;

  static const minReadingSize = 12;
  static const maxReadingSize = 19;
  static bool isValidReadingSize(num size) =>
      size.isFinite && size >= minReadingSize && size <= maxReadingSize;

  final ChatAppearanceMode? mode;
  final ChatLightPreset? lightPreset;
  final ChatDarkPreset? darkPreset;
  final ChatAppearanceLayout? layout;
  final double? readingSize;
  final AppearanceBackground? background;
  final double? backgroundDim;
  final double? backgroundBlur;
  final double? bubbleRadius;
  final double? bubbleBlur;
  final double? bubbleMaxWidth;
  final double? messageSpacing;
  final BubbleAlignment? bubbleAlignment;
  final bool? showAvatar;
  final bool? showName;
  final double? lineHeight;
  final ReadingFont? readingFont;
  final BackgroundImageSelection? backgroundImage;
  final ComposerStyle? composerStyle;
  final bool? glassDegradeOnLowPerf;

  bool get isEmpty => this == const ChatAppearanceOverrides.empty();

  /// 只替换给定的非空值；用 reset 将某一项重新交给全局设置。
  ChatAppearanceOverrides copyWith({
    ChatAppearanceMode? mode,
    ChatLightPreset? lightPreset,
    ChatDarkPreset? darkPreset,
    ChatAppearanceLayout? layout,
    double? readingSize,
    AppearanceBackground? background,
    double? backgroundDim,
    double? backgroundBlur,
    double? bubbleRadius,
    double? bubbleBlur,
    double? bubbleMaxWidth,
    double? messageSpacing,
    BubbleAlignment? bubbleAlignment,
    bool? showAvatar,
    bool? showName,
    double? lineHeight,
    ReadingFont? readingFont,
    BackgroundImageSelection? backgroundImage,
    ComposerStyle? composerStyle,
    bool? glassDegradeOnLowPerf,
  }) => ChatAppearanceOverrides(
    mode: mode ?? this.mode,
    lightPreset: lightPreset ?? this.lightPreset,
    darkPreset: darkPreset ?? this.darkPreset,
    layout: layout ?? this.layout,
    readingSize: readingSize ?? this.readingSize,
    background: background ?? this.background,
    backgroundDim: backgroundDim ?? this.backgroundDim,
    backgroundBlur: backgroundBlur ?? this.backgroundBlur,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
    bubbleBlur: bubbleBlur ?? this.bubbleBlur,
    bubbleMaxWidth: bubbleMaxWidth ?? this.bubbleMaxWidth,
    messageSpacing: messageSpacing ?? this.messageSpacing,
    bubbleAlignment: bubbleAlignment ?? this.bubbleAlignment,
    showAvatar: showAvatar ?? this.showAvatar,
    showName: showName ?? this.showName,
    lineHeight: lineHeight ?? this.lineHeight,
    readingFont: readingFont ?? this.readingFont,
    backgroundImage: backgroundImage ?? this.backgroundImage,
    composerStyle: composerStyle ?? this.composerStyle,
    glassDegradeOnLowPerf: glassDegradeOnLowPerf ?? this.glassDegradeOnLowPerf,
  );

  ChatAppearanceOverrides reset([ChatAppearanceField? field]) => field == null
      ? const ChatAppearanceOverrides.empty()
      : ChatAppearanceOverrides(
          mode: field == ChatAppearanceField.mode ? null : mode,
          lightPreset: field == ChatAppearanceField.lightPreset
              ? null
              : lightPreset,
          darkPreset: field == ChatAppearanceField.darkPreset
              ? null
              : darkPreset,
          layout: field == ChatAppearanceField.layout ? null : layout,
          readingSize: field == ChatAppearanceField.readingSize
              ? null
              : readingSize,
          background: field == ChatAppearanceField.background
              ? null
              : background,
          backgroundDim: field == ChatAppearanceField.backgroundDim
              ? null
              : backgroundDim,
          backgroundBlur: field == ChatAppearanceField.backgroundBlur
              ? null
              : backgroundBlur,
          bubbleRadius: field == ChatAppearanceField.bubbleRadius
              ? null
              : bubbleRadius,
          bubbleBlur: field == ChatAppearanceField.bubbleBlur
              ? null
              : bubbleBlur,
          bubbleMaxWidth: field == ChatAppearanceField.bubbleMaxWidth
              ? null
              : bubbleMaxWidth,
          messageSpacing: field == ChatAppearanceField.messageSpacing
              ? null
              : messageSpacing,
          bubbleAlignment: field == ChatAppearanceField.bubbleAlignment
              ? null
              : bubbleAlignment,
          showAvatar: field == ChatAppearanceField.showAvatar
              ? null
              : showAvatar,
          showName: field == ChatAppearanceField.showName ? null : showName,
          lineHeight: field == ChatAppearanceField.lineHeight
              ? null
              : lineHeight,
          readingFont: field == ChatAppearanceField.readingFont
              ? null
              : readingFont,
          backgroundImage: field == ChatAppearanceField.backgroundImage
              ? null
              : backgroundImage,
          composerStyle: field == ChatAppearanceField.composerStyle
              ? null
              : composerStyle,
          glassDegradeOnLowPerf:
              field == ChatAppearanceField.glassDegradeOnLowPerf
              ? null
              : glassDegradeOnLowPerf,
        );

  @override
  bool operator ==(Object other) =>
      other is ChatAppearanceOverrides &&
      other.mode == mode &&
      other.lightPreset == lightPreset &&
      other.darkPreset == darkPreset &&
      other.layout == layout &&
      other.readingSize == readingSize &&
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
      other.lineHeight == lineHeight &&
      other.readingFont == readingFont &&
      other.backgroundImage == backgroundImage &&
      other.composerStyle == composerStyle &&
      other.glassDegradeOnLowPerf == glassDegradeOnLowPerf;

  @override
  int get hashCode => Object.hash(
    mode,
    lightPreset,
    darkPreset,
    layout,
    readingSize,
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
    lineHeight,
    readingFont,
    backgroundImage,
    composerStyle,
    glassDegradeOnLowPerf,
  );
}
