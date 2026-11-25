// 验证配色选择仅覆盖对应亮度槽，快捷排版和字号保留其余会话选择。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_appearance_scope.dart';

const NyxAppearance _defaults = (
  mode: ThemeMode.system,
  lightPreset: NyxTheme.paperInk,
  darkPreset: NyxTheme.darkStar,
  layout: NyxLayoutMode.novel,
  readingSize: 13.5,
  background: AppearanceBackground.plain,
  backgroundDim: 0.0,
  backgroundBlur: 0.0,
  bubbleRadius: 18.0,
  bubbleBlur: 0.0,
  bubbleMaxWidth: 310.0,
  messageSpacing: 12.0,
  bubbleAlignment: BubbleAlignment.bySpeaker,
  showAvatar: false,
  showName: true,
  lineHeight: null,
  readingFont: ReadingFont.system,
);

void main() {
  test('选择同亮度预设仍继承模式，跨亮度再显式覆盖', () {
    final same = ChatAppearanceAdapter.selectPreset(
      null,
      _defaults,
      NyxTheme.parchment,
      Brightness.light,
    );
    expect(
      same,
      ChatAppearanceOverrides(lightPreset: ChatLightPreset.parchment),
    );
    final opposite = ChatAppearanceAdapter.selectPreset(
      same,
      _defaults,
      NyxTheme.indigoMist,
      Brightness.light,
    );
    expect(
      opposite,
      same.copyWith(
        mode: ChatAppearanceMode.dark,
        darkPreset: ChatDarkPreset.indigoMist,
      ),
    );
    final resolved = ChatAppearanceAdapter.resolve(opposite, _defaults);
    expect(resolved.mode, ThemeMode.dark);
    expect(resolved.readingSize, _defaults.readingSize);
    expect(resolved.layout, _defaults.layout);
  });

  test('快捷排版与字号不固化其他默认值，步进不会超过边界', () {
    final layout = ChatAppearanceAdapter.setLayout(null, NyxLayoutMode.galgame);
    expect(
      layout,
      ChatAppearanceOverrides(layout: ChatAppearanceLayout.galgame),
    );
    expect(
      ChatAppearanceAdapter.setReadingSize(layout, 19.25),
      layout.copyWith(readingSize: 19),
    );
    expect(
      ChatAppearanceAdapter.setReadingSize(layout, 11.75),
      layout.copyWith(readingSize: 12),
    );
  });
}
