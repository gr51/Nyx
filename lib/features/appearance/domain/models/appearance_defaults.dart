// 定义全局外观的持久值，只包含稳定标识与字号，不包含界面主题或会话覆盖。
enum AppearanceMode { light, dark, system }

enum LightPresetId { paperInk, parchment }

enum DarkPresetId { darkStar, indigoMist }

enum AppearanceLayout { bubble, novel, galgame }

typedef AppearanceDefaults = ({
  AppearanceMode mode,
  LightPresetId lightPreset,
  DarkPresetId darkPreset,
  AppearanceLayout layout,
  double readingSize,
});
