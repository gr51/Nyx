// 组装用量统计页：扁平分段筛选、指标 Bento 卡片、输入/输出占比条与交互式每日趋势柱状图。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_skeleton.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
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
    final report = _model.report;
    return NyxPageScaffold(
      title: '用量统计',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
        children: [
          NyxSegmentedControl<UsageWindow>(
            key: const Key('usage-period-selector'),
            compact: true,
            segments: [
              for (final window in UsageWindow.values)
                NyxSegment<UsageWindow>(
                  value: window,
                  label: usageWindowLabel(window),
                ),
            ],
            selected: _model.window,
            onChanged: _model.selectWindow,
          ),
          if (_model.supportsPurpose) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              key: const Key('usage-purpose-selector'),
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  for (final purpose in <UsagePurpose?>[
                    null,
                    ...UsagePurpose.values,
                  ])
                    NyxOptionChip(
                      label: usagePurposeLabel(purpose),
                      selected: _model.purpose == purpose,
                      compact: true,
                      onTap: () => _model.selectPurpose(purpose),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (_model.loading && report == null)
            const NyxSkeletonShimmer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: NyxSkeletonBox(height: 84, radius: 14)),
                      SizedBox(width: 12),
                      Expanded(child: NyxSkeletonBox(height: 84, radius: 14)),
                    ],
                  ),
                  SizedBox(height: 12),
                  NyxSkeletonBox(height: 180, radius: 14),
                  SizedBox(height: 12),
                  NyxSkeletonBox(height: 96, radius: 14),
                ],
              ),
            )
          else if (_model.error != null)
            NyxNoticeBanner(
              message: _model.error!,
              actions: [
                TextButton(onPressed: _model.load, child: const Text('重试')),
              ],
            )
          else if (report != null)
            ..._reportBody(context, report),
        ],
      ),
    );
  }

  List<Widget> _reportBody(BuildContext context, UsageReport report) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final muted = theme.textTheme.bodySmall?.copyWith(color: nyx.muted);
    final rate = report.successRate;
    final missing = [
      report.input.unknownCount,
      report.output.unknownCount,
    ].reduce((a, b) => a > b ? a : b);
    final hasRequests = report.daily.any((day) => day.requestCount > 0);
    final inputKnown = report.input.known;
    final outputKnown = report.output.known;
    final knownTotal = inputKnown + outputKnown;
    final inputRatio = knownTotal > 0 ? inputKnown / knownTotal : 0.0;
    final outputRatio = knownTotal > 0 ? outputKnown / knownTotal : 0.0;

    return [
      Row(
        children: [
          Expanded(
            child: _StatBentoCard(
              icon: Icons.bolt_rounded,
              title: '请求次数',
              value: formatUsageCount(report.requestCount),
              detail: report.requestCount == 0
                  ? '暂无请求'
                  : '成功率 ${((rate ?? 0) * 100).toStringAsFixed(0)}%',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _StatBentoCard(
              icon: Icons.data_usage_rounded,
              title: 'Token 总量',
              value: formatTokenAmount(report.total),
              detail:
                  '入 ${formatTokenAmount(report.input)} · 出 ${formatTokenAmount(report.output)}',
            ),
          ),
        ],
      ),
      if (knownTotal > 0) ...[
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '输入 / 输出分布',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${(inputRatio * 100).round()}% / ${(outputRatio * 100).round()}%',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.text,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      children: [
                        if (inputKnown > 0)
                          Expanded(
                            flex: inputKnown,
                            child: ColoredBox(
                              color: nyx.accent.withValues(alpha: 0.35),
                            ),
                          ),
                        if (inputKnown > 0 && outputKnown > 0)
                          SizedBox(width: 2, child: ColoredBox(color: nyx.surface)),
                        if (outputKnown > 0)
                          Expanded(
                            flex: outputKnown,
                            child: ColoredBox(color: nyx.accent),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _LegendItem(
                      color: nyx.accent.withValues(alpha: 0.35),
                      label: '输入',
                      value: formatTokenAmount(report.input),
                    ),
                    _LegendItem(
                      color: nyx.accent,
                      label: '输出',
                      value: formatTokenAmount(report.output),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      '每日 Token 趋势',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 10,
                    children: [
                      _DotLegend(
                        color: nyx.accent.withValues(alpha: 0.38),
                        label: '输入',
                      ),
                      _DotLegend(color: nyx.accent, label: '输出'),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (!hasRequests)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Column(
                    children: [
                      Icon(
                        Icons.bar_chart_rounded,
                        size: 32,
                        color: nyx.muted.withValues(alpha: 0.5),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '当前时段暂无请求记录',
                        textAlign: TextAlign.center,
                        style: muted,
                      ),
                    ],
                  ),
                )
              else
                UsageDailyChart(daily: report.daily),
            ],
          ),
        ),
      ),
      if (missing > 0) ...[
        const SizedBox(height: 10),
        Text('$missing 次请求的 Token 用量由服务端未上报', style: muted),
      ],
      if (report.query.purpose != null && report.untaggedCount > 0) ...[
        const SizedBox(height: 4),
        Text(
          '另有 ${report.untaggedCount} 次历史请求未区分用途，计入「全部用途」',
          style: muted,
        ),
      ],
    ];
  }
}

class _StatBentoCard extends StatelessWidget {
  const _StatBentoCard({
    required this.icon,
    required this.title,
    required this.value,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: nyx.surfaceAlt,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(icon, size: 15, color: nyx.muted),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: nyx.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted)),
        Text(
          value,
          style: theme.textTheme.labelMedium?.copyWith(
            color: nyx.text,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _DotLegend extends StatelessWidget {
  const _DotLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: context.nyx.muted,
        ),
      ),
    ],
  );
}
