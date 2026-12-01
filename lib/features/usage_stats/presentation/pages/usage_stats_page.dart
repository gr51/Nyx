// 展示本地请求与服务商报告的 Token 用量，提供按日柱状图与读屏汇总。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/presentation/view_models/usage_stats_view_model.dart';

// 汇总不保留各字段的缺报数；不完整汇总只将已报告部分作为下界显示。
String _reportedCountLabel(
  UsageTotals usage,
  int count,
  String Function(int) format,
) {
  if (usage.completeUsageCount == usage.requestCount) return format(count);
  return count > 0 ? '≥${format(count)}' : '未确认';
}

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

  String _periodLabel(UsagePeriod period) => switch (period) {
    UsagePeriod.last24Hours => '24 小时',
    UsagePeriod.last7Days => '7 天',
    UsagePeriod.last30Days => '30 天',
    UsagePeriod.all => '全部',
  };

  String _formatCount(int value) {
    if (value >= 1000000000000) {
      return '${(value / 1000000000000).toStringAsFixed(1)}T';
    }
    if (value >= 1000000000) {
      return '${(value / 1000000000).toStringAsFixed(1)}B';
    }
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final summary = _model.summary;
    return NyxPageScaffold(
      title: '用量统计',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<UsagePeriod>(
              key: const Key('usage-period-selector'),
              showSelectedIcon: false,
              segments: [
                for (final period in UsagePeriod.values)
                  ButtonSegment<UsagePeriod>(
                    value: period,
                    label: Text(_periodLabel(period)),
                  ),
              ],
              selected: {_model.period},
              onSelectionChanged: (selection) =>
                  _model.selectPeriod(selection.first),
            ),
          ),
          const SizedBox(height: 16),
          if (_model.loading)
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
          else if (summary != null) ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final cards = [
                  _MetricCard(
                    title: '请求次数',
                    value: _formatCount(summary.requestCount),
                    subtitle:
                        '成功率 ${(summary.successRate * 100).toStringAsFixed(0)}%',
                  ),
                  _MetricCard(
                    title: '已报告 Token',
                    value: _reportedCountLabel(
                      summary,
                      summary.reportedTotalTokens,
                      _formatCount,
                    ),
                    subtitle:
                        '入 ${_reportedCountLabel(summary, summary.reportedInputTokens, _formatCount)} · 出 ${_reportedCountLabel(summary, summary.reportedOutputTokens, _formatCount)}',
                  ),
                ];
                if (constraints.maxWidth < 400 ||
                    MediaQuery.textScalerOf(context).scale(14) > 21) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      cards.first,
                      const SizedBox(height: 12),
                      cards.last,
                    ],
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
                      child: Text(
                        '请求日已报告 Token（UTC）',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '上段输入 · 下段输出 · ？计数不完整',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (summary.daily.isEmpty)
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
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final textScaler = MediaQuery.textScalerOf(context);
                          final width = math.max(
                            constraints.maxWidth,
                            summary.daily.length * textScaler.scale(80),
                          );
                          final chart = SizedBox(
                            width: width,
                            height: 130 + textScaler.scale(20),
                            child: CustomPaint(
                              painter: _DailyUsageBarPainter(
                                daily: summary.daily,
                                textScaler: textScaler,
                                inputColor:
                                    colors.primary.withValues(alpha: 0.45),
                                outputColor: colors.primary,
                                axisColor: colors.outlineVariant,
                                labelStyle: theme.textTheme.labelSmall
                                    ?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 10,
                                    ),
                              ),
                            ),
                          );
                          return width > constraints.maxWidth
                              ? SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  reverse: true,
                                  child: chart,
                                )
                              : chart;
                        },
                      ),
                  ],
                ),
              ),
            ),
            if (summary.completeUsageCount < summary.requestCount) ...[
              const SizedBox(height: 12),
              Text(
                '${summary.requestCount - summary.completeUsageCount} 次请求缺少输入或输出计数',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ],
      ),
    );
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

class _DailyUsageBarPainter extends CustomPainter {
  const _DailyUsageBarPainter({
    required this.daily,
    required this.inputColor,
    required this.outputColor,
    required this.axisColor,
    required this.labelStyle,
    required this.textScaler,
  });

  final List<DailyUsage> daily;
  final Color inputColor;
  final Color outputColor;
  final Color axisColor;
  final TextStyle? labelStyle;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (daily.isEmpty) return;
    final items = daily;
    final labelHeight = textScaler.scale(20);
    final chartHeight = math.max(16.0, size.height - labelHeight - 6);
    final baselineY = chartHeight;

    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      Paint()
        ..color = axisColor
        ..strokeWidth = 1,
    );

    final maxTotal = items.fold<int>(
      1,
      (peak, item) => math.max(
        peak,
        item.reportedInputTokens + item.reportedOutputTokens,
      ),
    );
    final slotWidth = size.width / items.length;
    final barWidth = math.min(22.0, slotWidth * 0.56);
    final inputPaint = Paint()..color = inputColor;
    final outputPaint = Paint()..color = outputColor;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final total = item.reportedInputTokens + item.reportedOutputTokens;
      final totalHeight = (total / maxTotal) * (chartHeight - 20);
      final outputHeight = total == 0
          ? 0.0
          : (item.reportedOutputTokens / total) * totalHeight;
      final inputHeight = totalHeight - outputHeight;
      final left = i * slotWidth + (slotWidth - barWidth) / 2;

      if (inputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              left,
              baselineY - totalHeight,
              barWidth,
              inputHeight,
            ),
            const Radius.circular(3),
          ),
          inputPaint,
        );
      }
      if (outputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              left,
              baselineY - outputHeight,
              barWidth,
              outputHeight,
            ),
            const Radius.circular(3),
          ),
          outputPaint,
        );
      }

      if (item.completeUsageCount < item.requestCount) {
        final marker = TextPainter(
          text: TextSpan(text: '？', style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout(maxWidth: slotWidth);
        marker.paint(
          canvas,
          Offset(
            i * slotWidth + (slotWidth - marker.width) / 2,
            math.max(0.0, baselineY - totalHeight - marker.height - 2),
          ),
        );
        marker.dispose();
      }

      final showLabel =
          items.length <= 7 || i == 0 || i == items.length - 1 || i.isEven;
      if (showLabel) {
        final text = '${item.day.year}/${item.day.month}/${item.day.day}';
        final painter = TextPainter(
          text: TextSpan(text: text, style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout(maxWidth: slotWidth + 12);
        painter.paint(
          canvas,
          Offset(
            (i * slotWidth + (slotWidth - painter.width) / 2).clamp(
              0.0,
              math.max(0.0, size.width - painter.width),
            ),
            baselineY + 4,
          ),
        );
        painter.dispose();
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    if (daily.isEmpty || size.isEmpty) return const [];
    final slotWidth = size.width / daily.length;

    return [
      for (final (index, usage) in daily.indexed)
        CustomPainterSemantics(
          key: ValueKey(usage.day),
          rect: Rect.fromLTWH(index * slotWidth, 0, slotWidth, size.height),
          properties: SemanticsProperties(
            label: _describeDay(usage),
            textDirection: TextDirection.ltr,
          ),
        ),
    ];
  };

  static String _describeDay(DailyUsage usage) {
    final day = usage.day;
    final missing = usage.requestCount - usage.completeUsageCount;
    String countLabel(int count) =>
        _reportedCountLabel(usage, count, (value) => '$value');

    return '${day.year} 年 ${day.month} 月 ${day.day} 日，UTC。'
        '请求 ${usage.requestCount} 次，成功 ${usage.successCount} 次。'
        '已报告 Token：输入 ${countLabel(usage.reportedInputTokens)}，'
        '输出 ${countLabel(usage.reportedOutputTokens)}，'
        '总量 ${countLabel(usage.reportedTotalTokens)}。'
        '${missing > 0 ? '$missing 次请求缺少输入或输出计数。' : ''}';
  }

  @override
  bool shouldRebuildSemantics(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily;

  @override
  bool shouldRepaint(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily ||
      oldDelegate.inputColor != inputColor ||
      oldDelegate.outputColor != outputColor ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.labelStyle != labelStyle ||
      oldDelegate.textScaler != textScaler;
}
