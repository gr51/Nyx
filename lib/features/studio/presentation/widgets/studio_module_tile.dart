// 定义工作室模块入口的不可变标题、摘要与点击回调数据。
import 'package:material_ui/material_ui.dart';

/// Callback-only module navigation entry used by [StudioPage].
@immutable
class StudioModuleTile {
  const StudioModuleTile({
    required this.title,
    required this.onTap,
    this.subtitle = '尚未配置',
    this.icon,
    this.group,
  });

  final String title;
  final VoidCallback onTap;
  final String subtitle;
  final IconData? icon;
  final String? group;
}
