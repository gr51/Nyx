// 向应用导航子树提供一个背景默认控制器与资源读取入口。
import 'package:flutter/widgets.dart';

import '../../domain/models/background_image.dart';
import '../view_models/background_image_view_model.dart';

class BackgroundImageScope extends InheritedNotifier<BackgroundImageViewModel> {
  const BackgroundImageScope({
    super.key,
    required BackgroundImageViewModel controller,
    required super.child,
  }) : super(notifier: controller);
  static BackgroundImageViewModel? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<BackgroundImageScope>()
      ?.notifier;
}

// 会话 null 继承工坊默认值；显式 none 不会回落到工坊图片。
class BackgroundImageSelectionScope extends InheritedWidget {
  const BackgroundImageSelectionScope({
    super.key,
    required this.selection,
    required super.child,
  });
  final BackgroundImageSelection? selection;
  static BackgroundImageSelection? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<BackgroundImageSelectionScope>()
      ?.selection;
  @override
  bool updateShouldNotify(BackgroundImageSelectionScope oldWidget) =>
      oldWidget.selection != selection;
}
