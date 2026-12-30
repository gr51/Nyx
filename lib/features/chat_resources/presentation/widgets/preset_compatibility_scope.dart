// 将外层装配的预设格式兼容用例提供给编辑、导入预览和会话选择子树。
import 'package:flutter/widgets.dart';

import '../../domain/services/preset_compatibility.dart';

class PresetCompatibilityScope extends InheritedWidget {
  const PresetCompatibilityScope({
    super.key,
    required this.compatibility,
    required super.child,
  });

  final PresetCompatibility compatibility;

  static PresetCompatibility of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<PresetCompatibilityScope>();
    if (scope == null) {
      throw StateError('PresetCompatibilityScope must be provided by the app');
    }
    return scope.compatibility;
  }

  @override
  bool updateShouldNotify(PresetCompatibilityScope oldWidget) =>
      !identical(compatibility, oldWidget.compatibility);
}
