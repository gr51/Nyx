// 组装用量页：时间窗与用途筛选、请求与已报告 Token 汇总、每日柱状图，缺报用量显示为未知。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_query.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/view_models/usage_stats_view_model.dart';
import 'package:nyx/features/usage_stats/presentation/widgets/usage_daily_chart.dart';
import 'package:nyx/features/usage_stats/presentation/widgets/usage_format.dart';

class UsageStatsPage extends StatefulWidget {
  const UsageStatsPage({super.key, required this.repository});

  final UsageStatsRepository repository;

  @override
  State<UsageStatsPage> createState() => _UsageStatsPageState();
}

class _UsageStatsPageState extends State<UsageStatsPage> {
  late final UsageStatsViewModel _model;

  @override
  void initState() {
    super.initState();
    _model = UsageStatsViewModel(repository: widget.repository);
    _model.addListener(_onModelChanged);
    unawaited(_model.load());
  }

  @override
  void didUpdateWidget(covariant UsageStatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository)) {
      _model.replaceRepository(widget.repository);
    }
  }

  void _onModelChanged() => setState(() {});

  @override
  void dispose() {
    _model.removeListener(_onModelChanged);
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final report = _model.report;
    return NyxPageScaffold(
      title: '用量统计',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<UsageWindow>(
              key: const Key('usage-period-selector'),
              showSelectedIcon: false,
              segments: [
                for (final window in UsageWindow.values)
                  ButtonSegment<UsageWindow>(
                    value: window,
                    label: Text(usageWindowLabel(window)),
                  ),
              ],
              selected: {_model.window},
              onSelectionChanged: (selection) =>
                  _model.selectWindow(selection.first),
            ),
          ),
          if (_model.supportsPurpose) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              key: const Key('usage-purpose-selector'),
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final purpose in <UsagePurpose?>[null, ...UsagePurpose.values])
                    ChoiceChip(
                      label: Text(usagePurposeLabel(purpose)),
                      selected: _model.purpose == purpose,
                      onSelected: (_) => _model.selectPurpose(purpose),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (_model.loading && report == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_model.error != null)
            Card(
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _model.error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                    TextButton(onPressed: _model.load, child: const Text('重试')),
                  ],
                ),
              ),
            )
          else if (report != null)
            ..._reportBody(context, report),
        ],
      ),
    );
  }

  List<Widget> _reportBody(BuildContext context, UsageReport report) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    final rate = report.successRate;
    final missing = [
      report.input.unknownCount,
      report.output.unknownCount,
    ].reduce((a, b) => a > b ? a : b);
    final hasRequests = report.daily.any((day) => day.requestCount > 0);
    return [
      LayoutBuilder(
        builder: (context, constraints) {
          final cards = [
            _MetricCard(
              title: '请求次数',
              value: formatUsageCount(report.requestCount),
              subtitle: '成功率 ${((rate ?? 0) * 100).toStringAsFixed(0)}%',
            ),
            _MetricCard(
              title: 'Token 用量',
              value: formatTokenAmount(report.total),
              subtitle:
                  '入 ${formatTokenAmount(report.input)} · 出 ${formatTokenAmount(report.output)}',
            ),
          ];
          if (constraints.maxWidth < 400 ||
              MediaQuery.textScalerOf(context).scale(14) > 21) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [cards.first, const SizedBox(height: 12), cards.last],
            );
          }
          return Row(
            children: [
              Expanded(child: cards.first),
              const SizedBox(width: 12),
              Expanded(child: cards.last),
            ],
          );
        },
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text('每日 Token 用量', style: theme.textTheme.titleSmall),
              ),
              const SizedBox(height: 6),
              Text('上段输入 · 下段输出 · ？含未知用量', style: muted),
              const SizedBox(height: 16),
              if (!hasRequests)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    '暂无请求记录',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else
                UsageDailyChart(daily: report.daily),
            ],
          ),
        ),
      ),
      if (missing > 0) ...[
        const SizedBox(height: 12),
        Text('$missing 次请求的 Token 用量未知', style: muted),
      ],
      if (report.query.purpose != null && report.untaggedCount > 0) ...[
        const SizedBox(height: 4),
        Text('另有 ${report.untaggedCount} 次请求未区分用途，只计入“全部用途”', style: muted),
      ],
    ];
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
  });

  final String title;
  final String value;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(value, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
