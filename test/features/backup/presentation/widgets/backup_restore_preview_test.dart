// 验证退役兼容分区在恢复预览中明确提示且不提供单独恢复选项。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/domain/backup_preview.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/presentation/widgets/backup_restore_preview.dart';

void main() {
  testWidgets(
    'active backup warns legacy runtime is omitted but allows active restore',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackupRestorePreview(
              preview: BackupPreview(
                createdAt: DateTime.utc(2026),
                sections: const [],
                availableSections: {BackupSection.sessions},
                containsRetiredCompatibility: true,
              ),
              selected: {BackupSection.sessions},
              onChanged: (_) {},
              onRestore: (_) async {},
              onCancel: () {},
            ),
          ),
        ),
      );
      expect(find.text('旧版兼容运行时数据不再恢复，其他所选数据可正常恢复。'), findsOneWidget);
      expect(find.text('兼容'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('backup-restore')))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'legacy-only archive explains no restorable sections and disables restore',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackupRestorePreview(
              preview: BackupPreview(
                createdAt: DateTime.utc(2026),
                sections: const [],
                availableSections: const {},
                containsRetiredCompatibility: true,
              ),
              selected: const {},
              onChanged: (_) {},
              onRestore: (_) async {},
              onCancel: () {},
            ),
          ),
        ),
      );
      expect(find.text('此备份仅包含已停用的旧版兼容运行时数据，当前没有可恢复内容。'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('backup-restore')))
            .onPressed,
        isNull,
      );
      expect(
        find.byKey(const Key('backup-retired-compatibility-notice')),
        findsOneWidget,
      );
    },
  );
}
