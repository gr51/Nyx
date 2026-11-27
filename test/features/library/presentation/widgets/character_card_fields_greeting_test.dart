// 验证多开场白支持横向页签、左右步进切换与新增移除交互。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/view_models/character_editor_view_model.dart';
import 'package:nyx/features/library/presentation/widgets/character_card_fields.dart';

class _FakeCharacterRepository extends Fake implements CharacterRepository {}

void main() {
  testWidgets('多开场白支持左右切换与页签增删编辑', (tester) async {
    final draft = CharacterEditorViewModel(
      _FakeCharacterRepository(),
      const CharacterCard(
        id: 'char-1',
        name: '林渡',
        description: '角色说明',
        tags: [],
        openingMessage: '第一句开场',
        alternateGreetings: ['第二句开场', '第三句开场'],
        source: TestCharacterSource.imported,
      ),
    );
    addTearDown(draft.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ListenableBuilder(
              listenable: draft,
              builder: (_, _) => CharacterCardFields(draft: draft),
            ),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('1 / 3'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('第一句开场').hitTestable(), findsOneWidget);
    expect(find.text('第二句开场').hitTestable(), findsNothing);

    await tester.tap(find.byTooltip('下一条开场白'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('第二句开场').hitTestable(), findsOneWidget);

    await tester.tap(find.text('备选 2'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    expect(find.text('第三句开场').hitTestable(), findsOneWidget);

    await tester.tap(find.text('添加开场白'));
    await tester.pumpAndSettle();
    expect(find.text('4 / 4'), findsOneWidget);

    await tester.tap(find.text('移除此开场白'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
