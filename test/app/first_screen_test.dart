// 验证首页排版和导航，通过内存会话仓库避免测试访问平台文件。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/ambient_scene.dart';
import 'package:nyx/app/widgets/nyx_entrance.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/presentation/pages/chat_appearance_page.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_preview.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_theme_grid.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';
import 'package:nyx/features/smart_import/presentation/widgets/character_import_sheet.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_composer.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_header.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_dialogue_box.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_galgame_stage.dart';
import 'package:nyx/main.dart';

import '../support/memory_character_repository.dart';
import '../support/memory_chat_session_repository.dart';
import '../support/memory_model_connection_repository.dart';
import '../support/memory_resource_catalog_repository.dart';
import '../support/memory_onboarding_repository.dart';

const _importPreviewMessage = '尚未选择文件';
const _appearanceCharacter = CharacterCard(
  id: 'appearance-test-character',
  name: '外观测试角色',
  description: '',
  tags: [],
  openingMessage: '你好。',
  format: CharacterCardFormat.v2,
);

void main() {
  const viewports = <String, Size>{
    '手机 360x800': Size(360, 800),
    '紧凑手机 320x640': Size(320, 640),
  };

  for (final viewport in viewports.entries) {
    group(viewport.key, () {
      testWidgets('直接进入聊天空态，没有底栏和虚构消息', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        _expectChatHome(tester);
        expect(find.text('消息'), findsNothing);
        expect(
          tester
              .widget<Scaffold>(find.byType(Scaffold).first)
              .bottomNavigationBar,
          isNull,
        );
        expect(_themeMode(tester), ThemeMode.light);
        final nyxTheme = Theme.of(tester.element(find.byType(ChatPage)))
            .extension<NyxTheme>();
        expect(nyxTheme?.bg, NyxTheme.paperInk.bg);
        expect(nyxTheme?.accent, NyxTheme.paperInk.accent);
        expect(find.byType(AmbientScene), findsNothing);
        expect(find.text('未选择角色'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.descendant(
            of: find.byType(ChatHeader),
            matching: find.byType(Divider),
          ),
          findsOneWidget,
        );
        expect(find.byType(ChatComposer), findsOneWidget);
        final composerRow = find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(Row),
        );
        expect(composerRow, findsOneWidget);
        expect(find.text('输入对话或 *动作*…'), findsOneWidget);
        expect(find.byTooltip('打开对话抽屉'), findsOneWidget);
        expect(find.byTooltip('打开当前会话侧栏'), findsOneWidget);
      });

      testWidgets('左抽屉进入角色，返回后聊天仍在', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _tap(tester, find.byTooltip('打开对话抽屉'));
        await _tap(tester, find.widgetWithText(OutlinedButton, '角色'));
        // The route animation starts only after the drawer has fully closed.
        await tester.pumpAndSettle();
        expect(find.text('角色'), findsWidgets);
        expect(find.text('林渡'), findsOneWidget);
        await _tap(tester, find.byType(BackButton));
        _expectChatHome(tester);
      });

      testWidgets('无会话时禁用会话模型、外观与搜索入口', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _tap(tester, find.byTooltip('打开当前会话侧栏'));
        expect(find.text('未选择会话'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, '外观'), findsNothing);
        expect(
          tester
              .widget<ListTile>(find.byKey(const Key('current-session-model')))
              .onTap,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, '会话内搜索'),
              )
              .onPressed,
          isNull,
        );
        await _tap(tester, find.byTooltip('关闭'));
        _expectChatHome(tester);
      });

      testWidgets('选择角色创建会话后可打开会话外观页', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _selectCharacter(tester);
        await _tap(tester, find.byTooltip('打开当前会话侧栏'));
        await _tap(tester, find.widgetWithText(FilledButton, '外观'));
        expect(find.byType(ChatAppearancePage), findsOneWidget);
        expect(find.text('主题'), findsOneWidget);
        expect(find.text('外观工坊'), findsNothing);
        expect(find.byType(AppearanceThemeGrid), findsOneWidget);
        expect(find.byType(AppearancePreview), findsNothing);
        await _tap(tester, find.byTooltip('返回'));
        expect(find.byType(ChatPage), findsOneWidget);
      });

      testWidgets('会话内搜索先关闭抽屉再显示搜索栏，可关闭', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _selectCharacter(tester);
        await _tap(tester, find.byTooltip('打开当前会话侧栏'));
        await _tap(tester, find.text('会话内搜索'));
        expect(find.byTooltip('关闭搜索'), findsOneWidget);
        await _tap(tester, find.byTooltip('关闭搜索'));
        expect(find.byTooltip('关闭搜索'), findsNothing);
        _expectChatHome(tester);
      });

      testWidgets('导入窗口可关闭，选择文件前不能确认导入', (tester) async {
        await _pumpApp(tester, size: viewport.value);
        await _tap(tester, find.widgetWithText(TextButton, '导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.byTooltip('关闭导入预览'));
        _expectChatHome(tester);

        await _tap(tester, find.widgetWithText(TextButton, '导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.text('取消'));
        _expectChatHome(tester);

        await _tap(tester, find.widgetWithText(TextButton, '导入角色卡'));
        _expectImportPreview();
        await tester.binding.handlePopRoute();
        await _pumpUi(tester);
        expect(find.text(_importPreviewMessage), findsNothing);
        _expectChatHome(tester);
      });

      testWidgets('2 倍字体下聊天、抽屉和角色导入仍可操作', (tester) async {
        await _pumpApp(tester, size: viewport.value, textScale: 2);
        _expectChatHome(tester);
        final chat = tester.element(find.byType(ChatPage));
        expect(MediaQuery.textScalerOf(chat).scale(16), 32);
        await _tap(tester, find.byTooltip('打开对话抽屉'));
        expect(find.text('还没有对话'), findsWidgets);
        await tester.binding.handlePopRoute();
        await _pumpUi(tester);
        await _tap(tester, find.widgetWithText(TextButton, '导入角色卡'));
        _expectImportPreview();
        await _tap(tester, find.text('取消'));
        _expectChatHome(tester);
      });
    });
  }

  testWidgets('会话外观只影响已选会话，不改变全局默认', (tester) async {
    await _pumpApp(tester, size: const Size(360, 800));
    await _selectCharacter(tester);
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    final drawer = find.byType(CurrentSessionDrawer);
    final chat = find.byType(ChatPage);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(
      app.theme!.extension<NyxTheme>()?.presetId,
      NyxThemePresetId.paperInk,
    );
    expect(_themeMode(tester), ThemeMode.light);

    for (final preset in [NyxTheme.darkStar, NyxTheme.parchment]) {
      await _tap(tester, find.widgetWithText(OutlinedButton, preset.name));
      expect(drawer, findsOneWidget, reason: '切换主题不关闭侧栏');
      _expectPreset(tester, drawer, preset);
      _expectPreset(tester, chat, preset);
      _expectGlobalPaperInk(tester);
    }
    await _tap(tester, find.widgetWithText(FilledButton, '外观'));
    expect(find.byType(ChatAppearancePage), findsOneWidget);
    expect(find.byType(AppearancePreview), findsNothing);
    final grid = find.byType(AppearanceThemeGrid);
    _expectPreset(tester, grid, NyxTheme.parchment);
    for (final preset in [NyxTheme.paperInk, NyxTheme.indigoMist]) {
      await _tap(tester, find.widgetWithText(OutlinedButton, preset.name));
      _expectPreset(tester, grid, preset);
      _expectGlobalPaperInk(tester);
    }
    await _tap(tester, find.byTooltip('返回'));
    expect(find.byType(ChatPage), findsOneWidget);
    _expectEntranceFinished(tester);
    _expectPreset(tester, chat, NyxTheme.indigoMist);
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    final swatch = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, '靛青薄雾'),
    );
    expect(swatch.style?.side?.resolve({})?.width, 2);
    _expectGlobalPaperInk(tester);
    expect(chat, findsOneWidget);
  });

  testWidgets('侧栏与会话外观直接同步排版和字号，未选会话没有示例消息', (tester) async {
    await _pumpApp(tester, size: const Size(320, 640));
    await _selectCharacter(tester);
    final selector = find.byType(SegmentedButton<NyxLayoutMode>);
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    for (final label in ['气泡', '小说', '视觉小说']) {
      expect(find.text(label), findsOneWidget);
    }
    final paper = find.widgetWithText(OutlinedButton, '纸墨星芒');
    final dark = find.widgetWithText(OutlinedButton, '暗夜星穹');
    expect(tester.getTopLeft(paper).dy, tester.getTopLeft(dark).dy);
    await _tap(tester, find.text('视觉小说'));
    await _tap(tester, find.byTooltip('增大字号'));
    expect(find.text('103%'), findsOneWidget);
    await _tap(tester, dark);
    expect(tester.widget<SegmentedButton<NyxLayoutMode>>(selector).selected, {
      NyxLayoutMode.galgame,
    });
    await _tap(tester, find.widgetWithText(FilledButton, '外观'));
    expect(find.byType(ChatAppearancePage), findsOneWidget);
    final appearanceSelector = find.descendant(
      of: find.byType(ChatAppearancePage),
      matching: find.byType(SegmentedButton<NyxLayoutMode>),
    );
    expect(
      tester
          .widget<SegmentedButton<NyxLayoutMode>>(appearanceSelector)
          .selected,
      {NyxLayoutMode.galgame},
    );
    expect(
      find.byType(GalgameDialogueBox),
      findsNothing,
      reason: '会话外观页只提供已生效控件，不挂载预览消息',
    );
    expect(find.text('15.0 像素'), findsOneWidget);
    await _tap(tester, find.text('小说模式'));
    expect(
      tester
          .widget<SegmentedButton<NyxLayoutMode>>(appearanceSelector)
          .selected,
      {NyxLayoutMode.novel},
    );
    await _tap(tester, find.byType(BackButton));

    _expectChatHome(tester);
    final nyx = tester.element(find.byType(ChatHeader)).nyx;
    expect(nyx.layoutMode, NyxLayoutMode.novel);
    expect(nyx.readingSize, closeTo(15, 1e-8));
    expect(find.byType(NyxGalgameStage), findsNothing);
    expect(find.text('星野 · 零'), findsNothing);
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    expect(tester.widget<SegmentedButton<NyxLayoutMode>>(selector).selected, {
      NyxLayoutMode.novel,
    });
  });

  testWidgets('窄屏两倍字号下先选择会话再切换主题与阅读排版', (tester) async {
    await _pumpApp(tester, size: const Size(320, 640), textScale: 2);
    await _selectCharacter(tester);
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    final galgame = find.descendant(
      of: find.byType(CurrentSessionDrawer),
      matching: find.text('视觉小说'),
    );
    await _tap(tester, galgame);
    await _tap(tester, find.widgetWithText(FilledButton, '外观'));
    expect(find.byType(ChatAppearancePage), findsOneWidget);
    expect(
      find.byType(GalgameDialogueBox),
      findsNothing,
      reason: '会话外观页只提供已生效控件，不挂载预览消息',
    );
    final appearanceSelector = find.descendant(
      of: find.byType(ChatAppearancePage),
      matching: find.byType(SegmentedButton<NyxLayoutMode>),
    );
    expect(
      tester
          .widget<SegmentedButton<NyxLayoutMode>>(appearanceSelector)
          .direction,
      Axis.vertical,
    );
    await _tap(
      tester,
      find.descendant(
        of: find.byType(ChatAppearancePage),
        matching: find.text('气泡模式'),
      ),
    );
    expect(find.byType(GalgameDialogueBox), findsNothing);
    expect(
      tester
          .widget<SegmentedButton<NyxLayoutMode>>(appearanceSelector)
          .selected,
      {NyxLayoutMode.bubble},
    );
  });

  testWidgets('会话内主题在跟随系统时保留同亮度选择，返回不重播入场', (tester) async {
    await _pumpApp(tester, size: const Size(360, 800));
    await _selectCharacter(tester);
    expect(_themeMode(tester), ThemeMode.light);
    final chat = find.byType(ChatPage);
    Navigator.of(tester.element(chat)).pushNamed('/settings');
    await _pumpUi(tester);
    expect(find.byType(SettingsPage), findsOneWidget);

    await _tap(tester, find.text('浅色'));
    expect(_themeMode(tester), ThemeMode.light);
    await _tap(tester, find.text('跟随系统'));
    expect(_themeMode(tester), ThemeMode.system);
    await _tap(tester, find.byType(BackButton));
    await _tap(tester, find.byTooltip('打开当前会话侧栏'));
    await _tap(tester, find.widgetWithText(OutlinedButton, '旧纸典藏'));
    expect(_themeMode(tester), ThemeMode.system);
    final globalBefore = tester
        .widget<MaterialApp>(find.byType(MaterialApp))
        .theme!
        .extension<NyxTheme>()!
        .presetId;
    expect(globalBefore, NyxThemePresetId.paperInk);
    _expectPreset(tester, chat, NyxTheme.parchment);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _pumpUi(tester);
    _expectPreset(tester, chat, NyxTheme.darkStar);
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .extension<NyxTheme>()!
          .presetId,
      globalBefore,
    );
    await _tap(tester, find.widgetWithText(OutlinedButton, '靛青薄雾'));
    expect(_themeMode(tester), ThemeMode.system);
    _expectPreset(tester, chat, NyxTheme.indigoMist);
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .extension<NyxTheme>()!
          .presetId,
      globalBefore,
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await _pumpUi(tester);
    _expectPreset(tester, chat, NyxTheme.parchment);
    await _tap(tester, find.widgetWithText(OutlinedButton, '靛青薄雾'));
    expect(_themeMode(tester), ThemeMode.system);
    _expectPreset(tester, chat, NyxTheme.indigoMist);
    expect(
      tester.element(find.byType(ChatHeader)).nyx.brightness,
      Brightness.dark,
    );
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .extension<NyxTheme>()!
          .presetId,
      globalBefore,
    );
    await tester.binding.handlePopRoute();
    await _pumpUi(tester);
    _expectEntranceFinished(tester);
    _expectChatHome(tester);
  });

  testWidgets('系统返回先关闭抽屉，再退出聊天之前保持根页', (tester) async {
    await _pumpApp(tester, size: const Size(360, 800));
    await _tap(tester, find.byTooltip('打开对话抽屉'));
    expect(find.text('还没有对话'), findsWidgets);
    await tester.binding.handlePopRoute();
    await _pumpUi(tester);
    _expectChatHome(tester);
  });

  testWidgets('减少动画模式不保留循环帧，聊天和导入仍可操作', (tester) async {
    await _pumpApp(tester, size: const Size(320, 640), disableAnimations: true);
    _expectChatHome(tester);
    expect(tester.binding.transientCallbackCount, 0);
    await _tap(tester, find.widgetWithText(TextButton, '导入角色卡'));
    _expectImportPreview();
    await _tap(tester, find.text('取消'));
    _expectChatHome(tester);
    expect(tester.binding.transientCallbackCount, 0);
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required Size size,
  double textScale = 1,
  bool disableAnimations = false,
}) async {
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: disableAnimations);

  await tester.pumpWidget(
    NyxApp(
      onboardingRepository: MemoryOnboardingRepository(completed: true),
      characterRepository: MemoryCharacterRepository()
        ..cards[_appearanceCharacter.id] = _appearanceCharacter,
      modelConnectionRepository: MemoryModelConnectionRepository(),
      chatSessionRepository: MemoryChatSessionRepository(),
      resourceRepository: MemoryResourceCatalogRepository(),
    ),
  );
  await tester.pump();
  await tester.pump(NyxEntrance.duration);
  await tester.pump(const Duration(milliseconds: 16));
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '渲染与交互不应产生异常或布局溢出');
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await _pumpUi(tester);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await _pumpUi(tester);
}

void _expectChatHome(WidgetTester tester) {
  expect(find.byType(ChatPage), findsOneWidget);
  expect(find.text('对话'), findsWidgets);
  expect(find.text(_importPreviewMessage), findsNothing);
}

Future<void> _selectCharacter(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('打开对话抽屉'));
  await _tap(tester, find.widgetWithText(OutlinedButton, '角色'));
  await tester.pumpAndSettle();
  await _tap(tester, find.text(_appearanceCharacter.name));
  await _pumpUi(tester);
  expect(find.byType(ChatPage), findsOneWidget);
}

void _expectEntranceFinished(WidgetTester tester) {
  expect(
    find.byKey(NyxEntrance.splashKey),
    findsNothing,
    reason: '设置返回与主题切换不能重播入场',
  );
}

void _expectImportPreview() {
  expect(find.byType(CharacterImportSheet), findsOneWidget);
  expect(find.text(_importPreviewMessage), findsOneWidget);
  expect(find.text('支持格式：PNG 角色卡、JSON'), findsOneWidget);
  expect(find.text('选择文件'), findsOneWidget);
  expect(find.widgetWithText(FilledButton, '确认导入'), findsOneWidget);
}

void _expectPreset(WidgetTester tester, Finder page, NyxTheme preset) {
  // ChatPage 位于局部 scope 的上游，实际聊天与控件必须从它的子树读取主题。
  final header = find.descendant(of: page, matching: find.byType(ChatHeader));
  final theme = Theme.of(
    tester.element(header.evaluate().isEmpty ? page : header),
  );
  expect(theme.extension<NyxTheme>()?.presetId, preset.presetId);
  expect(theme.scaffoldBackgroundColor, preset.bg);
  expect(theme.colorScheme.surface, preset.surface);
  expect(theme.colorScheme.primary, preset.accent);

  final drawer = find.descendant(of: page, matching: find.byType(Drawer));
  if (drawer.evaluate().isNotEmpty) {
    expect(tester.widget<Drawer>(drawer).backgroundColor, preset.surface);
  }
  final grid = find.descendant(
    of: page,
    matching: find.byType(AppearanceThemeGrid),
  );
  if (grid.evaluate().isEmpty) return;
  for (final option in NyxTheme.allPresets) {
    final button = tester.widget<OutlinedButton>(
      find.descendant(
        of: grid,
        matching: find.widgetWithText(OutlinedButton, option.name),
      ),
    );
    expect(button.style?.side?.resolve({})?.width, option == preset ? 2 : 1);
  }
}

void _expectGlobalPaperInk(WidgetTester tester) {
  final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
  expect(app.theme!.extension<NyxTheme>()!.presetId, NyxThemePresetId.paperInk);
  expect(app.themeMode, ThemeMode.light);
}

ThemeMode? _themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;
