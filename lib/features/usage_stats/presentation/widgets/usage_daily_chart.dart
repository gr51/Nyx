// 绘制每日已报告 Token 的堆叠柱状图，缺报日期标“？”，全部未知的日期画虚框而非 0 高度。
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';

import 'usage_format.dart';

class UsageDailyChart extends StatelessWidget {
  const UsageDailyChart({super.key, required this.daily});

  final List<DailyUsageCounters> daily;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final width = math.max(
          constraints.maxWidth,
          daily.length * textScaler.scale(daily.length > 7 ? 28 : 44),
        );
        final chart = SizedBox(
          width: width,
          height: 140 + textScaler.scale(20),
          child: CustomPaint(
            painter: _DailyUsageBarPainter(
              daily: daily,
              textScaler: textScaler,
              inputColor: colors.primary.withValues(alpha: 0.45),
              outputColor: colors.primary,
              unknownColor: colors.outline,
              axisColor: colors.outlineVariant,
              labelStyle: theme.textTheme.labelSmall?.copyWith(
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
    );
  }
}

class _DailyUsageBarPainter extends CustomPainter {
  const _DailyUsageBarPainter({
    required this.daily,
    required this.inputColor,
    required this.outputColor,
    required this.unknownColor,
    required this.axisColor,
    required this.labelStyle,
    required this.textScaler,
  });

  final List<DailyUsageCounters> daily;
  final Color inputColor;
  final Color outputColor;
  final Color unknownColor;
  final Color axisColor;
  final TextStyle? labelStyle;
  final TextScaler textScaler;

  int _stack(DailyUsageCounters item) => item.input.known + item.output.known;

  @override
  void paint(Canvas canvas, Size size) {
    if (daily.isEmpty) return;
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

    final maxTotal = daily.fold<int>(1, (peak, item) => math.max(peak, _stack(item)));
    final slotWidth = size.width / daily.length;
    final barWidth = math.min(22.0, slotWidth * 0.6);
    final inputPaint = Paint()..color = inputColor;
    final outputPaint = Paint()..color = outputColor;
    final unknownPaint = Paint()
      ..color = unknownColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final labelEvery = daily.length <= 7 ? 1 : (daily.length / 6).ceil();

    for (var i = 0; i < daily.length; i++) {
      final item = daily[i];
      final total = _stack(item);
      final usable = chartHeight - 20;
      final totalHeight = (total / maxTotal) * usable;
      final outputHeight = total == 0 ? 0.0 : (item.output.known / total) * totalHeight;
      final inputHeight = totalHeight - outputHeight;
      final left = i * slotWidth + (slotWidth - barWidth) / 2;
      var markerTop = baselineY - totalHeight;

      if (inputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, baselineY - totalHeight, barWidth, inputHeight),
            const Radius.circular(3),
          ),
          inputPaint,
        );
      }
      if (outputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, baselineY - outputHeight, barWidth, outputHeight),
            const Radius.circular(3),
          ),
          outputPaint,
        );
      }
      final unknown = item.input.unknownCount > 0 || item.output.unknownCount > 0;
      if (unknown && total == 0) {
        // 有请求但计数全部缺失：用低矮虚框表示存在未知用量，不能画成 0。
        final placeholder = math.min(18.0, usable / 4);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, baselineY - placeholder, barWidth, placeholder),
            const Radius.circular(3),
          ),
          unknownPaint,
        );
        markerTop = baselineY - placeholder;
      }
      if (unknown) {
        final marker = TextPainter(
          text: TextSpan(text: '？', style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout(maxWidth: slotWidth);
        marker.paint(
          canvas,
          Offset(
            i * slotWidth + (slotWidth - marker.width) / 2,
            math.max(0.0, markerTop - marker.height - 2),
          ),
        );
        marker.dispose();
      }

      if (i % labelEvery == 0 || i == daily.length - 1) {
        final painter = TextPainter(
          text: TextSpan(text: '${item.day.month}/${item.day.day}', style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        )..layout(maxWidth: math.max(slotWidth * labelEvery, slotWidth + 12));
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
            label: describeUsageDay(usage),
            textDirection: TextDirection.ltr,
          ),
        ),
    ];
  };

  @override
  bool shouldRebuildSemantics(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily;

  @override
  bool shouldRepaint(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily ||
      oldDelegate.inputColor != inputColor ||
      oldDelegate.outputColor != outputColor ||
      oldDelegate.unknownColor != unknownColor ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.labelStyle != labelStyle ||
      oldDelegate.textScaler != textScaler;
}

String describeUsageDay(DailyUsageCounters usage) {
  final day = usage.day;
  final head = '${day.year} 年 ${day.month} 月 ${day.day} 日。';
  if (usage.requestCount == 0) return '$head无请求。';
  String amount(TokenAmount value) => formatTokenAmount(value, (v) => '$v');
  final missing = math.max(usage.input.unknownCount, usage.output.unknownCount);
  return '$head请求 ${usage.requestCount} 次，成功 ${usage.successCount} 次。'
      '已报告 Token：输入 ${amount(usage.input)}，'
      '输出 ${amount(usage.output)}，'
      '总量 ${amount(usage.total)}。'
      '${missing > 0 ? '$missing 次请求用量未知。' : ''}';
}
