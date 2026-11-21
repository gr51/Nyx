import 'package:material_ui/material_ui.dart';

import '../features/library/presentation/library_screen.dart';
import 'theme/app_theme.dart';

class YetanApp extends StatefulWidget {
  const YetanApp({super.key});

  @override
  State<YetanApp> createState() => _YetanAppState();
}

class _YetanAppState extends State<YetanApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '夜谈',
      debugShowCheckedModeBanner: false,
      theme: buildYetanTheme(Brightness.light),
      darkTheme: buildYetanTheme(Brightness.dark),
      themeMode: _themeMode,
      home: LibraryScreen(
        themeMode: _themeMode,
        onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
      ),
    );
  }
}
