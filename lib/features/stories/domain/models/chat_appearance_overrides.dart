// 定义会话独有的外观选择；未设置的字段始终继承全局值。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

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
  }) {
    if (backgroundDim != null && !isValidBackgroundDim(backgroundDim!))
      throw RangeError.range(backgroundDim!, 0, 75, 'backgroundDim');
    if (backgroundBlur != null && !isValidBackgroundBlur(backgroundBlur!))
      throw RangeError.range(backgroundBlur!, 0, 20, 'backgroundBlur');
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
      backgroundBlur = null;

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
  }) => ChatAppearanceOverrides(
    mode: mode ?? this.mode,
    lightPreset: lightPreset ?? this.lightPreset,
    darkPreset: darkPreset ?? this.darkPreset,
    layout: layout ?? this.layout,
    readingSize: readingSize ?? this.readingSize,
    background: background ?? this.background,
    backgroundDim: backgroundDim ?? this.backgroundDim,
    backgroundBlur: backgroundBlur ?? this.backgroundBlur,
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
      other.backgroundBlur == backgroundBlur;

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
  );
}
