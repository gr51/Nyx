// 验证长期记忆页面将摘要记忆与结构化记忆表格统一为同一会话记忆视图。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/presentation/pages/tables_page.dart';

import '../../../tables/in_memory_sqlite_document_store.dart';

final class _FakeMemoryRepository implements MemoryRepository {
  @override
  Future<MemorySettings> loadSettings() async => const MemorySettings();

  @override
  Future<void> saveSettings(MemorySettings settings) async {}

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async => [
    MemoryEntry(
      id: 'mem-1',
      content: '林渡在暮色书馆见过旅人',
      createdAt: DateTime.utc(2026, 11, 28),
    ),
  ];

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> entries) async {}
}

void main() {
  testWidgets('长期记忆页面内嵌摘要记忆与记忆表格标签并可无缝切换', (tester) async {
    final now = DateTime.utc(2026, 11, 28);
    final store = InMemorySqliteDocumentStore(now: () => now);
    final tables = SqliteTableRepository(store: store, now: () => now);
    addTearDown(() async {
      await tables.dispose();
      await store.close();
    });
    await tables.createTable(
      'session-mem-1',
      TableSchema(
        id: 'characters',
        name: '人物档案表',
        columns: const [
          TableColumn(id: 'name', name: '姓名', type: TableColumnType.text),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MemorySettingsPage(
          repository: _FakeMemoryRepository(),
          sessionId: 'session-mem-1',
          sessionTitle: '书馆夜谈',
          tablesTabBuilder: (_) => TablesPage(
            repository: tables,
            sessionId: 'session-mem-1',
            embedded: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('长期记忆 · 书馆夜谈'), findsOneWidget);
    expect(find.text('摘要记忆'), findsOneWidget);
    expect(find.text('记忆表格'), findsOneWidget);
    expect(find.text('林渡在暮色书馆见过旅人'), findsOneWidget);
    expect(find.byKey(const Key('memory-entry-add')), findsOneWidget);

    await tester.tap(find.text('记忆表格'));
    await tester.pumpAndSettle();

    expect(find.text('结构化记忆表格 · 随本会话保存并按需注入'), findsOneWidget);
    expect(find.text('人物档案表'), findsOneWidget);
    expect(find.byKey(const Key('memory-entry-add')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
