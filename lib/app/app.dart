import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yetan/app/widgets/night_navigation_bar.dart';
import 'package:yetan/features/library/presentation/pages/library_page.dart';
import 'package:yetan/features/library/presentation/widgets/import_preview_sheet.dart';
import 'package:yetan/features/settings/presentation/pages/settings_page.dart';
import 'package:yetan/features/stories/presentation/pages/story_home_page.dart';

import 'theme/app_theme.dart';

class YetanApp extends StatefulWidget {
  const YetanApp({super.key});

  @override
  State<YetanApp> createState() => _YetanAppState();
}

class _YetanAppState extends State<YetanApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  void _changeThemeMode(ThemeMode mode) {
    if (mode == _themeMode) return;
    setState(() => _themeMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '夜谈',
      debugShowCheckedModeBanner: false,
      theme: buildYetanTheme(Brightness.light),
      darkTheme: buildYetanTheme(Brightness.dark),
      themeMode: _themeMode,
      home: _YetanHome(
        themeMode: _themeMode,
        onThemeModeChanged: _changeThemeMode,
      ),
    );
  }
}

class _YetanHome extends StatefulWidget {
  const _YetanHome({required this.themeMode, required this.onThemeModeChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<_YetanHome> createState() => _YetanHomeState();
}

class _YetanHomeState extends State<_YetanHome> {
  int _selectedIndex = 0;

  void _selectDestination(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
  }

  void _showImportPreview() {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => const ImportPreviewSheet(),
    );
  }

  Widget _buildTab(int index, Widget child) {
    final isActive = index == _selectedIndex;

    return TickerMode(
      enabled: isActive,
      child: ExcludeFocus(excluding: !isActive, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final overlayStyle =
        (theme.brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: colors.surfaceContainerLow,
            );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: SafeArea(
          // The bottom navigation owns the system navigation inset.
          bottom: false,
          child: IndexedStack(
            index: _selectedIndex,
            sizing: StackFit.expand,
            children: [
              _buildTab(
                0,
                StoryHomePage(
                  key: const PageStorageKey<String>('stories'),
                  onBrowseCharacters: () => _selectDestination(1),
                  onImportCharacter: _showImportPreview,
                ),
              ),
              _buildTab(
                1,
                LibraryPage(
                  key: const PageStorageKey<String>('characters'),
                  onImport: _showImportPreview,
                  onOpenSettings: () => _selectDestination(2),
                ),
              ),
              _buildTab(
                2,
                SettingsPage(
                  key: const PageStorageKey<String>('settings'),
                  themeMode: widget.themeMode,
                  onThemeModeChanged: widget.onThemeModeChanged,
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: NightNavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: _selectDestination,
        ),
      ),
    );
  }
}
