// 统一用量页的数值缩写、未知与下界标注，以及时间窗、用途文案。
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
]) {
  if (amount.isUnknown) return '未知';
  if (amount.isPartial) return '≥${format(amount.known)}';
  return format(amount.known);
}

String usageWindowLabel(UsageWindow window) => switch (window) {
  UsageWindow.today => '今天',
  UsageWindow.last7Days => '7 天',
  UsageWindow.last30Days => '30 天',
  UsageWindow.all => '全部',
};

String usagePurposeLabel(UsagePurpose? purpose) => switch (purpose) {
  null => '全部用途',
  UsagePurpose.chat => '聊天',
  UsagePurpose.summary => '摘要',
  UsagePurpose.plugin => '插件',
  UsagePurpose.translation => '翻译',
};
