// 验证设置页“角色表情”开关默认开启并能关闭。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/settings/presentation/pages/settings_page.dart';

Widget _page({
  bool? characterExpressions,
  required ValueChanged<bool> onChanged,
}) => MaterialApp(
  home: SettingsPage(
    themeMode: ThemeMode.system,
    onThemeModeChanged: (_) {},
    characterExpressions: characterExpressions ?? true,
    onCharacterExpressionsChanged: onChanged,
  ),
);

void main() {
  testWidgets('默认开启且说明随回复情绪切换', (tester) async {
    await tester.pumpWidget(_page(onChanged: (_) {}));
    final tile = find.byKey(const Key('settings-character-expressions'));
    expect(tile, findsOneWidget);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    expect(find.text('舞台立绘随回复情绪切换'), findsOneWidget);
  });

  testWidgets('关闭开关交给外观回调', (tester) async {
    final changes = <bool>[];
    await tester.pumpWidget(_page(onChanged: changes.add));
    await tester.tap(
      find.byKey(const Key('settings-character-expressions')),
    );
    await tester.pumpAndSettle();
    expect(changes, [false]);
  });

  testWidgets('未装配回调时不显示开关', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
        ),
      ),
    );
    expect(
      find.byKey(const Key('settings-character-expressions')),
      findsNothing,
    );
  });
}
