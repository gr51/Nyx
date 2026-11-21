import 'package:material_ui/material_ui.dart';

/// Content for the 我的 destination; the shared shell owns navigation and insets.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        Semantics(
          header: true,
          child: Text('我的', style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 24),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Semantics(
                  header: true,
                  child: Text('外观', style: theme.textTheme.titleMedium),
                ),
              ),
              RadioGroup<ThemeMode>(
                groupValue: themeMode,
                onChanged: (mode) {
                  if (mode != null && mode != themeMode) {
                    onThemeModeChanged(mode);
                  }
                },
                child: Column(
                  children: [
                    for (final option in const [
                      (
                        ThemeMode.system,
                        '跟随系统',
                        Icons.brightness_auto_outlined,
                      ),
                      (ThemeMode.light, '浅色', Icons.light_mode_outlined),
                      (ThemeMode.dark, '深色', Icons.dark_mode_outlined),
                    ])
                      RadioListTile<ThemeMode>(
                        value: option.$1,
                        selected: themeMode == option.$1,
                        activeColor: colors.primary,
                        selectedTileColor: Colors.transparent,
                        controlAffinity: ListTileControlAffinity.trailing,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 4,
                        ),
                        secondary: ExcludeSemantics(
                          child: Icon(
                            option.$3,
                            color: themeMode == option.$1
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                        title: Text(
                          option.$2,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Text(
                  '切换立即生效，仅在本次运行中保留，暂不保存到本地。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          '夜谈 · 版本 0.1.0（构建 1）',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
