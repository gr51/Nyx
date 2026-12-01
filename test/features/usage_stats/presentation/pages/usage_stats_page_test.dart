// 验证用量页窄屏大字、周期切换、极值、损坏账本重试与异步结果一致性。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/pages/usage_stats_page.dart';

void main() {
  testWidgets('320dp 两倍字体显示零值、极大值及全部周期', (tester) async {
    final repo = _UsageRepository();
    await _pump(tester, repo);
    expect(find.text('成功率 0%'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('暂无请求记录'), 120, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);

    repo.tokens = 5000 * 0x7fffffff;
    for (final period in UsagePeriod.values) {
      await tester.drag(find.byType(ListView), const Offset(0, 1800));
      await tester.pumpAndSettle();
      final selector = find.byKey(const Key('usage-period-selector'));
      final label = switch (period) {
        UsagePeriod.last24Hours => '今天',
        UsagePeriod.last7Days => '7 天',
        UsagePeriod.last30Days => '30 天',
        UsagePeriod.all => '全部',
      };
      final target = find.descendant(of: selector, matching: find.text(label));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(repo.periods.last, period);
      await tester.scrollUntilVisible(find.text('21.5T'), 120, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(find.text('入 10.7T · 出 10.7T'), 120, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('存储解析异常显示失败，修复后可重试', (tester) async {
    final repo = _UsageRepository()..corrupt = true;
    await _pump(tester, repo);
    expect(find.text('读取失败，请重试'), findsOneWidget);
    expect(repo.corrupt, isTrue);
    repo.corrupt = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('读取失败，请重试'), findsNothing);
    expect(find.text('成功率 0%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('较早完成的周期请求不能覆盖最新选择', (tester) async {
    final repo = _UsageRepository()..pending = true;
    await _pump(tester, repo, settle: false);
    final target = find.text('全部');
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
    repo.requests.last.complete(_summary(UsagePeriod.all, 20));
    await tester.pumpAndSettle();
    repo.requests.first.complete(_summary(UsagePeriod.last7Days, 7));
    await tester.pumpAndSettle();
    expect(find.text('20'), findsOneWidget);
    expect(find.text('7'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

UsageSummary _summary(UsagePeriod period, int count, [int tokens = 0]) => UsageSummary(
  period: period, asOf: DateTime.utc(2026, 11, 28), requestCount: count,
  successCount: count, inputTokens: tokens, outputTokens: tokens,
  // 页面只展示服务商报告的用量；全部请求报告完整时才显示具体数值。
  completeUsageCount: count, reportedTotalTokens: tokens * 2,
  daily: tokens == 0 ? [] : [for (var i = 0; i < 30; i++) DailyUsage(day: DateTime.utc(2026, 10, 30 + i), requestCount: 1, successCount: 1, inputTokens: tokens ~/ 30, outputTokens: tokens ~/ 30, completeUsageCount: 1, reportedTotalTokens: tokens ~/ 15)],
);

class _UsageRepository implements UsageStatsRepository {
  int tokens = 0;
  bool pending = false;
  bool corrupt = false;
  final periods = <UsagePeriod>[];
  final requests = <Completer<UsageSummary>>[];
  @override
  Future<void> record(UsageRecord record) async {}
  @override
  Future<UsageSummary> summarize({UsagePeriod period = UsagePeriod.all, DateTime? now}) {
    periods.add(period);
    if (corrupt) return Future.error(const FormatException('invalid JSON'));
    if (!pending) return Future.value(_summary(period, tokens == 0 ? 0 : 5000, tokens));
    final request = Completer<UsageSummary>();
    requests.add(request);
    return request.future;
  }
}

Future<void> _pump(WidgetTester tester, UsageStatsRepository repo, {bool settle = true}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!), home: UsageStatsPage(repository: repo)));
  if (settle) await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
