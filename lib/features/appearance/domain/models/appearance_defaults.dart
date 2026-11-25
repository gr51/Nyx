// 定义全局外观的持久值，只包含稳定标识与字号，不包含界面主题或会话覆盖。
enum AppearanceMode { light, dark, system }

enum LightPresetId { paperInk, parchment }

enum DarkPresetId { darkStar, indigoMist }

enum AppearanceLayout { bubble, novel, galgame }

enum AppearanceBackground { plain, mist, paper }

bool isValidBackgroundDim(num value) =>
    value.isFinite && value >= 0 && value <= 75;
bool isValidBackgroundBlur(num value) =>
    value.isFinite && value >= 0 && value <= 20;

typedef AppearanceDefaults = ({
  AppearanceMode mode,
  LightPresetId lightPreset,
  DarkPresetId darkPreset,
  AppearanceLayout layout,
  double readingSize,
  AppearanceBackground background,
  double backgroundDim,
  double backgroundBlur,
});
