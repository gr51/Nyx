// 统一用量页的数值缩写、未知与下界标注，以及时间窗、用途文案。
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_query.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_report.dart';

String formatUsageCount(int value) {
  if (value >= 1000000000000) {
    return '${(value / 1000000000000).toStringAsFixed(1)}T';
  }
  if (value >= 1000000000) return '${(value / 1000000000).toStringAsFixed(1)}B';
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
  return '$value';
}

/// 全部缺报显示“未知”；部分缺报只把已报告部分作为下界。
String formatTokenAmount(
  TokenAmount amount, [
  String Function(int) format = formatUsageCount,
  NyxStrings? strings,
]) {
  if (amount.isUnknown) return strings?.text('未知', 'Unknown') ?? '未知';
  if (amount.isPartial) return '≥${format(amount.known)}';
  return format(amount.known);
}

String usageWindowLabel(UsageWindow window, {NyxStrings? strings}) =>
    switch (window) {
      UsageWindow.today => strings?.text('今天', 'Today') ?? '今天',
      UsageWindow.last7Days => strings?.text('7 天', '7D') ?? '7 天',
      UsageWindow.last30Days => strings?.text('30 天', '30D') ?? '30 天',
      UsageWindow.all => strings?.text('全部', 'All') ?? '全部',
    };

String usagePurposeLabel(UsagePurpose? purpose, {NyxStrings? strings}) =>
    switch (purpose) {
      null => strings?.text('全部用途', 'All Uses') ?? '全部用途',
      UsagePurpose.chat => strings?.text('聊天', 'Chat') ?? '聊天',
      UsagePurpose.summary => strings?.text('摘要', 'Summary') ?? '摘要',
      UsagePurpose.plugin => strings?.text('插件', 'Plugin') ?? '插件',
      UsagePurpose.translation => strings?.text('翻译', 'Translation') ?? '翻译',
    };
