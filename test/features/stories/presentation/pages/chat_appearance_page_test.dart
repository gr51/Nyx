// 验证会话外观页只回传当前会话选择，并在禁用时阻止更改。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/pages/chat_appearance_page.dart';

const NyxAppearance _defaults = (
  mode: ThemeMode.light,
  lightPreset: NyxTheme.paperInk,
  darkPreset: NyxTheme.darkStar,
  layout: NyxLayoutMode.bubble,
  readingSize: 14.5,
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
  testWidgets('恢复全局只回传 null', (tester) async {
    final changes = <ChatAppearanceOverrides?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ChatAppearancePage(
          overrides: ChatAppearanceOverrides(readingSize: 16),
          defaults: _defaults,
          onChanged: changes.add,
        ),
      ),
    );
    await tester.ensureVisible(find.text('恢复全局'));
    await tester.tap(find.text('恢复全局'));
    expect(changes, [null]);
  });

  testWidgets('禁用时不能误改或恢复外观', (tester) async {
    final changes = <ChatAppearanceOverrides?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ChatAppearancePage(
          overrides: ChatAppearanceOverrides(readingSize: 17),
          defaults: _defaults,
          onChanged: changes.add,
          enabled: false,
        ),
      ),
    );
    final reset = find.widgetWithText(OutlinedButton, '恢复全局');
    await tester.ensureVisible(reset);
    expect(tester.widget<OutlinedButton>(reset).onPressed, isNull);
    await tester.tap(reset);
    expect(changes, isEmpty);
  });
}
