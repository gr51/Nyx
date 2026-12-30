// 绘制带参考线与点选详情条的每日 Token 堆叠柱状图，缺报日期以虚框标记。
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';

import 'usage_format.dart';

class UsageDailyChart extends StatefulWidget {
  const UsageDailyChart({super.key, required this.daily});

  final List<DailyUsageCounters> daily;

  @override
  State<UsageDailyChart> createState() => _UsageDailyChartState();
}

class _UsageDailyChartState extends State<UsageDailyChart> {
  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant UsageDailyChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.daily.length != widget.daily.length) {
      _selectedIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final daily = widget.daily;
    final selected =
        _selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < daily.length
        ? daily[_selectedIndex!]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selected != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: nyx.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Text(
                  '${selected.day.month}/${selected.day.day}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: nyx.text,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    selected.requestCount == 0
                        ? s.text('无请求', 'No requests')
                        : s.text(
                            '${selected.requestCount} 次 · 入 ${formatTokenAmount(selected.input, formatUsageCount, s)} · 出 ${formatTokenAmount(selected.output, formatUsageCount, s)}',
                            '${selected.requestCount} req · In ${formatTokenAmount(selected.input, formatUsageCount, s)} · Out ${formatTokenAmount(selected.output, formatUsageCount, s)}',
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: nyx.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final textScaler = MediaQuery.textScalerOf(context);
            final width = math.max(
              constraints.maxWidth,
              daily.length * textScaler.scale(daily.length > 7 ? 28 : 42),
            );
            final height = 148 + textScaler.scale(20);
            final chart = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) {
                if (daily.isEmpty || width <= 0) return;
                final slotWidth = width / daily.length;
                final idx = (details.localPosition.dx / slotWidth)
                    .floor()
                    .clamp(0, daily.length - 1);
                setState(
                  () => _selectedIndex = _selectedIndex == idx ? null : idx,
                );
              },
              child: SizedBox(
                width: width,
                height: height,
                child: CustomPaint(
                  painter: _DailyUsageBarPainter(
                    daily: daily,
                    selectedIndex: _selectedIndex,
                    strings: s,
                    textScaler: textScaler,
                    inputColor: nyx.accent.withValues(alpha: 0.36),
                    outputColor: nyx.accent,
                    highlightColor: nyx.surfaceAlt,
                    unknownColor: nyx.muted.withValues(alpha: 0.6),
                    gridColor: nyx.border.withValues(alpha: 0.5),
                    axisColor: nyx.border,
                    labelStyle: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                      fontSize: 10,
                    ),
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
    );
  }
}

class _DailyUsageBarPainter extends CustomPainter {
  const _DailyUsageBarPainter({
    required this.daily,
    required this.selectedIndex,
    required this.strings,
    required this.inputColor,
    required this.outputColor,
    required this.highlightColor,
    required this.unknownColor,
    required this.gridColor,
    required this.axisColor,
    required this.labelStyle,
    required this.textScaler,
  });

  final List<DailyUsageCounters> daily;
  final int? selectedIndex;
  final NyxStrings strings;
  final Color inputColor;
  final Color outputColor;
  final Color highlightColor;
  final Color unknownColor;
  final Color gridColor;
  final Color axisColor;
  final TextStyle? labelStyle;
  final TextScaler textScaler;

  int _stack(DailyUsageCounters item) => item.input.known + item.output.known;

  @override
  void paint(Canvas canvas, Size size) {
    if (daily.isEmpty) return;
    final labelHeight = textScaler.scale(20);
    final topPad = 14.0;
    final baselineY = math.max(topPad + 20, size.height - labelHeight - 6);
    final usable = baselineY - topPad;

    final maxTotal = daily.fold<int>(
      1,
      (peak, item) => math.max(peak, _stack(item)),
    );

    // 柔和水平参考网格线（50% 与 100%）
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.7;
    for (final ratio in const [0.5, 1.0]) {
      final y = baselineY - usable * ratio;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    canvas.drawLine(
      Offset(0, baselineY),
      Offset(size.width, baselineY),
      Paint()
        ..color = axisColor
        ..strokeWidth = 0.9,
    );

    // 顶部最大值轻量标尺
    if (maxTotal > 1) {
      final peakLabel = TextPainter(
        text: TextSpan(text: formatUsageCount(maxTotal), style: labelStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      peakLabel.paint(canvas, Offset(0, math.max(0, topPad - peakLabel.height - 2)));
      peakLabel.dispose();
    }

    final slotWidth = size.width / daily.length;
    final barWidth = math.min(20.0, math.max(6.0, slotWidth * 0.56));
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
      final totalHeight = (total / maxTotal) * usable;
      final outputHeight = total == 0
          ? 0.0
          : (item.output.known / total) * totalHeight;
      final inputHeight = totalHeight - outputHeight;
      final left = i * slotWidth + (slotWidth - barWidth) / 2;
      var markerTop = baselineY - totalHeight;

      if (selectedIndex == i) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              i * slotWidth + 2,
              topPad - 4,
              math.max(0, slotWidth - 4),
              baselineY - topPad + 4,
            ),
            const Radius.circular(6),
          ),
          Paint()..color = highlightColor,
        );
      }

      if (inputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              left,
              baselineY - totalHeight,
              barWidth,
              math.max(2, inputHeight),
            ),
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
            bottomLeft: outputHeight <= 0
                ? const Radius.circular(2)
                : Radius.zero,
            bottomRight: outputHeight <= 0
                ? const Radius.circular(2)
                : Radius.zero,
          ),
          inputPaint,
        );
      }
      if (outputHeight > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              left,
              baselineY - outputHeight,
              barWidth,
              math.max(2, outputHeight),
            ),
            topLeft: inputHeight <= 0
                ? const Radius.circular(4)
                : Radius.zero,
            topRight: inputHeight <= 0
                ? const Radius.circular(4)
                : Radius.zero,
            bottomLeft: const Radius.circular(2),
            bottomRight: const Radius.circular(2),
          ),
          outputPaint,
        );
      }
      final unknown =
          item.input.unknownCount > 0 || item.output.unknownCount > 0;
      if (unknown && total == 0) {
        final placeholder = math.min(16.0, usable / 4);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, baselineY - placeholder, barWidth, placeholder),
            const Radius.circular(4),
          ),
          unknownPaint,
        );
        markerTop = baselineY - placeholder;
      }
      if (unknown && total == 0) {
        final marker = TextPainter(
          text: TextSpan(text: '?', style: labelStyle),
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

      if (i % labelEvery == 0 || i == daily.length - 1 || i == selectedIndex) {
        final painter = TextPainter(
          text: TextSpan(
            text: '${item.day.month}/${item.day.day}',
            style: i == selectedIndex
                ? labelStyle?.copyWith(fontWeight: FontWeight.w700)
                : labelStyle,
          ),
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
            baselineY + 5,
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
            label: describeUsageDay(usage, strings: strings),
            textDirection: TextDirection.ltr,
          ),
        ),
    ];
  };

  @override
  bool shouldRebuildSemantics(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily ||
      oldDelegate.strings.isEnglish != strings.isEnglish;

  @override
  bool shouldRepaint(_DailyUsageBarPainter oldDelegate) =>
      oldDelegate.daily != daily ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.inputColor != inputColor ||
      oldDelegate.outputColor != outputColor ||
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.unknownColor != unknownColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.labelStyle != labelStyle ||
      oldDelegate.textScaler != textScaler;
}

String describeUsageDay(DailyUsageCounters usage, {NyxStrings? strings}) {
  final day = usage.day;
  final isEn = strings?.isEnglish ?? false;
  if (isEn) {
    final head = '${day.year}-${day.month}-${day.day}. ';
    if (usage.requestCount == 0) return '${head}No requests.';
    String amount(TokenAmount value) =>
        formatTokenAmount(value, (v) => '$v', strings);
    final missing = math.max(
      usage.input.unknownCount,
      usage.output.unknownCount,
    );
    final requests = usage.requestCount == 1 ? 'request' : 'requests';
    final missingRequests = missing == 1
        ? 'request did not report usage'
        : 'requests did not report usage';
    return '$head${usage.requestCount} $requests, ${usage.successCount} succeeded. '
        'Tokens: input ${amount(usage.input)}, '
        'output ${amount(usage.output)}, '
        'total ${amount(usage.total)}.'
        '${missing > 0 ? ' $missing $missingRequests.' : ''}';
  }
  final head = '${day.year} 年 ${day.month} 月 ${day.day} 日。';
  if (usage.requestCount == 0) return '$head无请求。';
  String amount(TokenAmount value) =>
      formatTokenAmount(value, (v) => '$v', strings);
  final missing = math.max(usage.input.unknownCount, usage.output.unknownCount);
  return '$head请求 ${usage.requestCount} 次，成功 ${usage.successCount} 次。'
      'Token 输入 ${amount(usage.input)}，'
      '输出 ${amount(usage.output)}，'
      '总量 ${amount(usage.total)}。'
      '${missing > 0 ? '$missing 次请求用量未知。' : ''}';
}
