// 验证局部主题继承系统亮度、即时跟随更改且不影响外层主题。
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_appearance_scope.dart';

const NyxAppearance _defaults = (
  mode: ThemeMode.system,
  lightPreset: NyxTheme.parchment,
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
  testWidgets('消息更新复用主题，外观变化才更新主题和系统图标', (tester) async {
    final probe = GlobalKey();
    late StateSetter rebuild;
    var message = 0;
    ChatAppearanceOverrides? overrides;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return ChatAppearanceScope(
              overrides: overrides,
              defaults: _defaults,
              child: SizedBox(key: probe, child: Text('Message $message')),
            );
          },
        ),
      ),
    );
    final before = Theme.of(probe.currentContext!);
    rebuild(() => message++);
    await tester.pump();
    expect(Theme.of(probe.currentContext!), same(before));
    expect(find.text('Message 1'), findsOneWidget);

    rebuild(() {
      overrides = ChatAppearanceOverrides(mode: ChatAppearanceMode.dark);
    });
    await tester.pump();
    expect(Theme.of(probe.currentContext!), isNot(same(before)));
    expect(probe.currentContext!.nyx.brightness, Brightness.dark);
    final overlay = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.descendant(
            of: find.byType(ChatAppearanceScope),
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          ),
        )
        .value;
    expect(overlay.statusBarIconBrightness, Brightness.light);
    expect(
      tester.element(find.byType(ChatAppearanceScope)).nyx.presetId,
      NyxThemePresetId.paperInk,
    );
  });

  testWidgets('只在会话子树应用主题，系统亮度变化无需等待动画', (tester) async {
    final platformBrightness = ValueNotifier(Brightness.dark);
    addTearDown(platformBrightness.dispose);
    final probe = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        builder: (context, child) => ValueListenableBuilder<Brightness>(
          valueListenable: platformBrightness,
          builder: (context, brightness, _) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(platformBrightness: brightness),
            child: child!,
          ),
        ),
        home: ChatAppearanceScope(
          overrides: ChatAppearanceOverrides(
            darkPreset: ChatDarkPreset.indigoMist,
            layout: ChatAppearanceLayout.galgame,
            readingSize: 18,
          ),
          defaults: _defaults,
          child: SizedBox(key: probe),
        ),
      ),
    );
    expect(probe.currentContext!.nyx.presetId, NyxThemePresetId.indigoMist);
    expect(probe.currentContext!.nyx.layoutMode, NyxLayoutMode.galgame);
    expect(probe.currentContext!.nyx.readingSize, 18);
    platformBrightness.value = Brightness.light;
    await tester.pump();
    expect(probe.currentContext!.nyx.presetId, NyxThemePresetId.parchment);
    expect(
      tester.element(find.byType(ChatAppearanceScope)).nyx.presetId,
      NyxThemePresetId.paperInk,
    );
  });
}
