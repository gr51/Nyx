// 验证长期记忆持久化页面、回收站、存储管理与用量统计页面的交互和展示。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/memory/presentation/pages/memory_settings_page.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/presentation/pages/storage_management_page.dart';
import 'package:nyx/features/trash/domain/models/trash_item.dart';
import 'package:nyx/features/trash/domain/repositories/trash_repository.dart';
import 'package:nyx/features/trash/presentation/pages/trash_page.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/pages/usage_stats_page.dart';

final class _FakeMemoryRepo implements SessionMemoryRepository {
  MemorySettings settings = const MemorySettings();
  final Map<String, List<MemoryEntry>> entries = {};
  final Map<String, MemoryInjectionSettings?> injectionSettings = {};

  @override
  Future<MemorySettings> loadSettings() async => settings;

  @override
  Future<void> saveSettings(MemorySettings value) async => settings = value;

  @override
  Future<List<MemoryEntry>> loadEntries(String sessionId) async =>
      entries[sessionId] ?? const [];

  @override
  Future<void> saveEntries(String sessionId, List<MemoryEntry> value) async {
    entries[sessionId] = List.of(value);
  }

  @override
  Future<SessionMemory> loadSessionMemory(String sessionId) async => (
    entries: await loadEntries(sessionId),
    injectionSettings: injectionSettings[sessionId],
  );

  @override
  Future<void> saveSessionInjectionSettings(
    String sessionId,
    MemoryInjectionSettings? value,
  ) async {
    injectionSettings[sessionId] = value;
  }
}

final class _FakeTrashRepo implements TrashRepository {
  final List<TrashItem> items = [
    TrashItem(
      id: 't1',
      category: TrashItemCategory.session,
      originalId: 's1',
      title: '测试对话一',
      deletedAt: DateTime.now().toUtc().subtract(const Duration(days: 2)),
      payload: const {'id': 's1'},
    ),
    TrashItem(
      id: 't2',
      category: TrashItemCategory.worldbook,
      originalId: 'w1',
      title: '世界书设定',
      deletedAt: DateTime.now().toUtc().subtract(const Duration(days: 1)),
      payload: const {'id': 'w1'},
    ),
  ];

  @override
  Future<int> cleanExpired({DateTime? now}) async => 0;

  @override
  Future<List<TrashItem>> list({TrashItemCategory? category}) async => [
    for (final item in items)
      if (category == null || item.category == category) item,
  ];

  @override
  Future<TrashItem> moveToTrash(TrashItem item) async {
    items.add(item);
    return item;
  }

  @override
  Future<bool> permanentlyDelete(String id) async {
    final before = items.length;
    items.removeWhere((e) => e.id == id);
    return items.length != before;
  }

  @override
  Future<TrashItem?> takeForRestore(String id) async {
    final idx = items.indexWhere((e) => e.id == id);
    if (idx < 0) return null;
    return items.removeAt(idx);
  }
}

final class _FakeStorageRepo implements StorageStatsRepository {
  int cacheBytes = 4096;

  @override
  Future<int> clearTemporaryCache() async {
    final cleared = cacheBytes;
    cacheBytes = 0;
    return cleared;
  }

  @override
  Future<StorageUsageSnapshot> scan() async => StorageUsageSnapshot([
    const StorageUsage(
      category: StorageCategory.sessions,
      fileCount: 3,
      byteCount: 10240,
    ),
    StorageUsage(
      category: StorageCategory.temporaryCache,
      fileCount: cacheBytes > 0 ? 2 : 0,
      byteCount: cacheBytes,
    ),
  ]);
}

final class _FakeUsageRepo implements UsageStatsRepository {
  @override
  Future<void> record(UsageRecord record) async {}

  @override
  Future<UsageSummary> summarize({
    UsagePeriod period = UsagePeriod.all,
    DateTime? now,
  }) async {
    final today = DateTime.utc(2026, 11, 26);
    return UsageSummary(
      period: period,
      asOf: today,
      requestCount: 12,
      successCount: 11,
      inputTokens: 15000,
      outputTokens: 6000,
      completeUsageCount: 12,
      reportedTotalTokens: 21000,
      daily: [
        DailyUsage(
          day: today.subtract(const Duration(days: 1)),
          requestCount: 5,
          successCount: 5,
          inputTokens: 6000,
          outputTokens: 2500,
          completeUsageCount: 5,
          reportedTotalTokens: 8500,
        ),
        DailyUsage(
          day: today,
          requestCount: 7,
          successCount: 6,
          inputTokens: 9000,
          outputTokens: 3500,
          completeUsageCount: 7,
          reportedTotalTokens: 12500,
        ),
      ],
    );
  }
}

void main() {
  testWidgets('MemorySettingsPage 持久化开关与会话记忆条目', (tester) async {
    final repo = _FakeMemoryRepo();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: MemorySettingsPage(
          repository: repo,
          sessionId: 'session-1',
          sessionTitle: '星海漫游',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(repo.injectionSettings['session-1']?.longTermEnabled, isTrue);
    expect(repo.settings.longTermEnabled, isFalse);

    await tester.tap(find.byKey(const Key('memory-entry-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('memory-entry-editor')),
      '主角与艾拉在北境灯塔立下约定',
    );
    await tester.tap(find.byKey(const Key('memory-entry-save')));
    await tester.pumpAndSettle();

    expect(repo.entries['session-1'], hasLength(1));
    await tester.scrollUntilVisible(
      find.text('主角与艾拉在北境灯塔立下约定'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('主角与艾拉在北境灯塔立下约定'), findsOneWidget);
  });

  testWidgets('TrashPage 支持分类筛选与一键恢复', (tester) async {
    final repo = _FakeTrashRepo();
    TrashItem? restored;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: TrashPage(
          repository: repo,
          onRestoreItem: (item) async {
            restored = item;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试对话一'), findsOneWidget);
    expect(find.text('世界书设定'), findsOneWidget);

    await tester.tap(find.byKey(const Key('trash-filter-worldbook')));
    await tester.pumpAndSettle();
    expect(find.text('测试对话一'), findsNothing);
    expect(find.text('世界书设定'), findsOneWidget);

    await tester.tap(find.byKey(const Key('trash-restore-t2')));
    await tester.pumpAndSettle();
    expect(restored?.id, 't2');
    expect(find.text('回收站为空'), findsOneWidget);
  });

  testWidgets('StorageManagementPage 展示分类空间并安全清理缓存', (tester) async {
    final repo = _FakeStorageRepo();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: StorageManagementPage(repository: repo),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('14.0 KB'), findsOneWidget);

    await tester.tap(find.byKey(const Key('storage-clear-cache')));
    await tester.pumpAndSettle();
    expect(repo.cacheBytes, 0);
    // 清理后总占用与唯一非空分类同为 10.0 KB，按总占用节点核对。
    expect(
      tester.widget<Text>(find.byKey(const Key('storage-total-bytes'))).data,
      '10.0 KB',
    );
  });

  testWidgets('UsageStatsPage 展示周期汇总指标与柱状图', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: UsageStatsPage(repository: _FakeUsageRepo()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('21.0K'), findsOneWidget);
    expect(find.text('每日 Token 用量'), findsOneWidget);
  });
}
