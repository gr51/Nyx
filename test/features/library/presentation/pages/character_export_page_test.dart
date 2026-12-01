// 验证角色卡导出入口的无障碍语义、显式触发、取消静默和失败重试。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/presentation/pages/library_page.dart';

import '../../../../support/memory_character_repository.dart';

void main() {
  testWidgets('export is accessible and does not select or import a card', (
    tester,
  ) async {
    final completion = Completer<CharacterExportResult>();
    final repository = MemoryCharacterRepository()
      ..onExport = (_) => completion.future;
    var selections = 0;
    var imports = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          repository: repository,
          onImport: () async {
            imports++;
            return null;
          },
          onSelect: (_) => selections++,
          onOpenSettings: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.exportAttempts, 0);
    final menu = find.byTooltip('林渡的更多操作');
    await tester.ensureVisible(menu);
    expect(
      tester.getSemantics(menu),
      isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
    );
    semantics.dispose();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出为 JSON'));
    await tester.pump();
    expect(repository.exportAttempts, 1);
    expect(selections, 0);
    expect(imports, 0);
    final busy = tester.widget<PopupMenuButton<Object?>>(
      find.ancestor(
        of: find.byTooltip('正在导出林渡'),
        matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
      ),
    );
    expect(busy.enabled, isFalse);
    completion.complete(CharacterExportResult.cancelled);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byTooltip('林渡的更多操作'), findsOneWidget);
  });

  testWidgets('failure offers retry without revealing private error details', (
    tester,
  ) async {
    final repository = MemoryCharacterRepository()
      ..onExport = (_) async {
        throw const FormatException('/data/private/session.json');
      };
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          repository: repository,
          onImport: () async => null,
          onSelect: (_) {},
          onOpenSettings: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('林渡的更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出为 JSON'));
    await tester.pumpAndSettle();
    expect(find.textContaining('/data/'), findsNothing);
    expect(find.text('无法保存角色卡，请重试并选择其他位置'), findsOneWidget);
    repository.onExport = (_) async => CharacterExportResult.saved;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(repository.exportAttempts, 2);
    expect(find.text('已导出角色卡'), findsOneWidget);
  });
}
