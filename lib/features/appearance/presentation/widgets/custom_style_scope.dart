// 向应用导航子树提供已保存的工坊气泡样式及其控制器。
import 'package:flutter/widgets.dart';

import '../view_models/custom_style_view_model.dart';

class CustomStyleScope extends InheritedNotifier<CustomStyleViewModel> {
  const CustomStyleScope({
    super.key,
    required CustomStyleViewModel controller,
    required super.child,
  }) : super(notifier: controller);

  static CustomStyleViewModel? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CustomStyleScope>()?.notifier;
}
