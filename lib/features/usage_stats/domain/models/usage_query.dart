// 定义用量页的本地日历时间窗与用途筛选条件，并给出时间窗的起点。
import 'usage_record.dart';

enum UsageWindow { today, last7Days, last30Days, all }

final class UsageQuery {
  const UsageQuery({this.window = UsageWindow.last7Days, this.purpose});

  final UsageWindow window;

  /// null 表示全部用途，包括未标注用途的请求。
  final UsagePurpose? purpose;

  /// 按设备本地日历日计算，今天从本地零点起；全部返回 null。
  DateTime? startFor(DateTime now) {
    final local = now.toLocal();
    final days = switch (window) {
      UsageWindow.today => 0,
      UsageWindow.last7Days => 6,
      UsageWindow.last30Days => 29,
      UsageWindow.all => null,
    };
    if (days == null) return null;
    return DateTime(local.year, local.month, local.day - days);
  }

  /// 有界时间窗的日历天数，用于补齐无请求的日期。
  int? get dayCount => switch (window) {
    UsageWindow.today => 1,
    UsageWindow.last7Days => 7,
    UsageWindow.last30Days => 30,
    UsageWindow.all => null,
  };

  @override
  bool operator ==(Object other) =>
      other is UsageQuery && other.window == window && other.purpose == purpose;

  @override
  int get hashCode => Object.hash(window, purpose);
}
