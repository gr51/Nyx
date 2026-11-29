// 验证存储管理展示各本机分类，且清理临时缓存后刷新用量并保留用户数据。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/storage_stats/domain/models/storage_usage.dart';
import 'package:nyx/features/storage_stats/domain/repositories/storage_stats_repository.dart';
import 'package:nyx/features/storage_stats/presentation/pages/storage_management_page.dart';

void main() {
  testWidgets('temporary cache enables clear and leaves user data visible', (tester) async {
    final repository = _Storage();
    await tester.pumpWidget(MaterialApp(home: StorageManagementPage(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.text('对话、记忆与变量'), findsOneWidget);
    expect(find.text('临时缓存'), findsOneWidget);
    expect(find.text('酒馆兼容包'), findsNothing);
    expect(find.text('兼容必需依赖'), findsNothing);
    expect(find.text('兼容远程媒体缓存'), findsNothing);
    final clear = find.byKey(const Key('storage-clear-cache'));
    expect(tester.widget<FilledButton>(clear).onPressed, isNotNull);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(repository.clears, 1);
    expect(repository.scans, 2);
    expect(tester.widget<FilledButton>(clear).onPressed, isNull);
    expect(find.text('150 B'), findsOneWidget);
    expect(find.text('1 项 · 50 B'), findsOneWidget);
  });
}

final class _Storage implements StorageStatsRepository {
  int scans = 0;
  int clears = 0;

  @override
  Future<StorageUsageSnapshot> scan() async {
    scans++;
    return StorageUsageSnapshot([
      const StorageUsage(category: StorageCategory.sessions, fileCount: 1, byteCount: 100),
      const StorageUsage(category: StorageCategory.resourceCatalog, fileCount: 1, byteCount: 50),
      if (clears == 0)
        const StorageUsage(category: StorageCategory.temporaryCache, fileCount: 1, byteCount: 20),
    ]);
  }

  @override
  Future<int> clearTemporaryCache() async { clears++; return 20; }
}
