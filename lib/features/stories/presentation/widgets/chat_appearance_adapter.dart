// 在会话领域值与界面主题之间转换，不把继承的全局值写回会话。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_appearance_overrides.dart';

abstract final class ChatAppearanceAdapter {
  static NyxAppearance resolve(
    ChatAppearanceOverrides? overrides,
    NyxAppearance defaults, {
    NyxLayoutMode? layoutOverride,
  }) => (
    mode: switch (overrides?.mode) {
      null => defaults.mode,
      ChatAppearanceMode.system => ThemeMode.system,
      ChatAppearanceMode.light => ThemeMode.light,
      ChatAppearanceMode.dark => ThemeMode.dark,
    },
    lightPreset: switch (overrides?.lightPreset) {
      null => defaults.lightPreset,
      ChatLightPreset.paperInk => NyxTheme.paperInk,
      ChatLightPreset.parchment => NyxTheme.parchment,
    },
    darkPreset: switch (overrides?.darkPreset) {
      null => defaults.darkPreset,
      ChatDarkPreset.darkStar => NyxTheme.darkStar,
      ChatDarkPreset.indigoMist => NyxTheme.indigoMist,
    },
    layout:
        layoutOverride ??
        switch (overrides?.layout) {
          null => defaults.layout,
          ChatAppearanceLayout.bubble => NyxLayoutMode.bubble,
          ChatAppearanceLayout.novel => NyxLayoutMode.novel,
          ChatAppearanceLayout.galgame => NyxLayoutMode.galgame,
        },
    readingSize: overrides?.readingSize ?? defaults.readingSize,
    background: overrides?.background ?? defaults.background,
    backgroundDim: overrides?.backgroundDim ?? defaults.backgroundDim,
    backgroundBlur: overrides?.backgroundBlur ?? defaults.backgroundBlur,
    bubbleRadius: overrides?.bubbleRadius ?? defaults.bubbleRadius,
    bubbleBlur: overrides?.bubbleBlur ?? defaults.bubbleBlur,
    bubbleMaxWidth: overrides?.bubbleMaxWidth ?? defaults.bubbleMaxWidth,
    messageSpacing: overrides?.messageSpacing ?? defaults.messageSpacing,
    bubbleAlignment: overrides?.bubbleAlignment ?? defaults.bubbleAlignment,
    showAvatar: overrides?.showAvatar ?? defaults.showAvatar,
    showName: overrides?.showName ?? defaults.showName,
    lineHeight: overrides?.lineHeight ?? defaults.lineHeight,
    readingFont: overrides?.readingFont ?? defaults.readingFont,
  );

  static Brightness brightnessFor(
    ThemeMode mode,
    Brightness platformBrightness,
  ) => switch (mode) {
    ThemeMode.system => platformBrightness,
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
  };

  static ChatAppearanceOverrides setLayout(
    ChatAppearanceOverrides? overrides,
    NyxLayoutMode layout,
  ) => (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
    layout: switch (layout) {
      NyxLayoutMode.bubble => ChatAppearanceLayout.bubble,
      NyxLayoutMode.novel => ChatAppearanceLayout.novel,
      NyxLayoutMode.galgame => ChatAppearanceLayout.galgame,
    },
  );

  static ChatAppearanceOverrides setReadingSize(
    ChatAppearanceOverrides? overrides,
    double size,
  ) => (overrides ?? const ChatAppearanceOverrides.empty()).copyWith(
    // 快捷步进可能从非半级字号起步，只限制有限值越过的边界。
    readingSize: size.isFinite
        ? size.clamp(nyxMinReadingSize, nyxMaxReadingSize)
        : size,
  );

  /// 只覆盖选中的配色槽；亮度匹配时保留原有的模式（包括继承和跟随系统）。
  static ChatAppearanceOverrides selectPreset(
    ChatAppearanceOverrides? overrides,
    NyxAppearance defaults,
    NyxTheme preset,
    Brightness platformBrightness,
  ) {
    final current = overrides ?? const ChatAppearanceOverrides.empty();
    final active = brightnessFor(
      resolve(current, defaults).mode,
      platformBrightness,
    );
    final mode = active == preset.brightness
        ? current.mode
        : (preset.brightness == Brightness.light
              ? ChatAppearanceMode.light
              : ChatAppearanceMode.dark);
    return switch (preset.presetId) {
      NyxThemePresetId.paperInk => current.copyWith(
        mode: mode,
        lightPreset: ChatLightPreset.paperInk,
      ),
      NyxThemePresetId.parchment => current.copyWith(
        mode: mode,
        lightPreset: ChatLightPreset.parchment,
      ),
      NyxThemePresetId.darkStar => current.copyWith(
        mode: mode,
        darkPreset: ChatDarkPreset.darkStar,
      ),
      NyxThemePresetId.indigoMist => current.copyWith(
        mode: mode,
        darkPreset: ChatDarkPreset.indigoMist,
      ),
    };
  }
}
