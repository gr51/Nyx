// 定义会话独有的外观选择；未设置的字段始终继承全局值。
enum ChatAppearanceMode { system, light, dark }

enum ChatLightPreset { paperInk, parchment }

enum ChatDarkPreset { darkStar, indigoMist }

enum ChatAppearanceLayout { bubble, novel, galgame }

enum ChatAppearanceField { mode, lightPreset, darkPreset, layout, readingSize }

final class ChatAppearanceOverrides {
  ChatAppearanceOverrides({
    this.mode,
    this.lightPreset,
    this.darkPreset,
    this.layout,
    this.readingSize,
  }) {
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
      readingSize = null;

  static const minReadingSize = 12;
  static const maxReadingSize = 19;
  static bool isValidReadingSize(num size) =>
      size.isFinite && size >= minReadingSize && size <= maxReadingSize;

  final ChatAppearanceMode? mode;
  final ChatLightPreset? lightPreset;
  final ChatDarkPreset? darkPreset;
  final ChatAppearanceLayout? layout;
  final double? readingSize;

  bool get isEmpty => this == const ChatAppearanceOverrides.empty();

  /// 只替换给定的非空值；用 reset 将某一项重新交给全局设置。
  ChatAppearanceOverrides copyWith({
    ChatAppearanceMode? mode,
    ChatLightPreset? lightPreset,
    ChatDarkPreset? darkPreset,
    ChatAppearanceLayout? layout,
    double? readingSize,
  }) => ChatAppearanceOverrides(
    mode: mode ?? this.mode,
    lightPreset: lightPreset ?? this.lightPreset,
    darkPreset: darkPreset ?? this.darkPreset,
    layout: layout ?? this.layout,
    readingSize: readingSize ?? this.readingSize,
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
        );

  @override
  bool operator ==(Object other) =>
      other is ChatAppearanceOverrides &&
      other.mode == mode &&
      other.lightPreset == lightPreset &&
      other.darkPreset == darkPreset &&
      other.layout == layout &&
      other.readingSize == readingSize;

  @override
  int get hashCode =>
      Object.hash(mode, lightPreset, darkPreset, layout, readingSize);
}
