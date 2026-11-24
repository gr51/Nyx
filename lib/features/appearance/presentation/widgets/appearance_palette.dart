// 将外观预览配色选项映射到应用主题及画布、气泡和文字颜色。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// Local preview choices backed by the app's prototype theme tokens.
enum AppearancePalette { paper, midnight, parchment, indigo }

extension AppearancePaletteValues on AppearancePalette {
  NyxTheme get theme => switch (this) {
    AppearancePalette.paper => NyxTheme.paperInk,
    AppearancePalette.midnight => NyxTheme.darkStar,
    AppearancePalette.parchment => NyxTheme.parchment,
    AppearancePalette.indigo => NyxTheme.indigoMist,
  };

  String get label => theme.name;
  Color get canvas => theme.bg;
  Color get bubble => theme.bubbleAi;
  Color get ink => theme.text;
  Color get muted => theme.muted;
}
