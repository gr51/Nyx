// 定义工坊模块入口的不可变标题、当前值与点击回调数据。
import 'package:material_ui/material_ui.dart';

/// Callback-only module navigation entry used by [StudioPage].
@immutable
class StudioModuleTile {
  const StudioModuleTile({
    required this.title,
    required this.onTap,
    this.value,
    this.icon,
    this.group,
  });

  final String title;
  final VoidCallback onTap;

  /// 行尾显示的当前值；未读取或无可显示值时为空。
  final String? value;
  final IconData? icon;
  final String? group;
}
