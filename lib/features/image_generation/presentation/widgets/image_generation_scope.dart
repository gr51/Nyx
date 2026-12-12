// 提供会话内图像生成作用域，让所有聊天布局模式（气泡/小说流/视觉小说）共享并行调度器。
import 'package:material_ui/material_ui.dart';

import '../../domain/services/image_generation_scheduler.dart';

class ImageGenerationScope extends InheritedWidget {
  const ImageGenerationScope({
    super.key,
    required this.scheduler,
    required this.sessionId,
    required this.onOpenStudio,
    required this.onOpenSettings,
    required super.child,
  });

  final ImageGenerationScheduler scheduler;
  final String? sessionId;
  final void Function({String? messageKey, String? sceneText}) onOpenStudio;
  final VoidCallback onOpenSettings;

  static ImageGenerationScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ImageGenerationScope>();

  @override
  bool updateShouldNotify(ImageGenerationScope oldWidget) =>
      !identical(scheduler, oldWidget.scheduler) ||
      sessionId != oldWidget.sessionId;
}
