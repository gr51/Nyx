// 统一读取系统的减弱动效偏好，并给出随之归零的过渡时长。
import 'package:flutter/widgets.dart';

abstract final class NyxMotion {
  /// State changes inside a control: a badge, a check mark, a revealed field.
  static const short = Duration(milliseconds: 180);

  /// Content that changes size or is replaced as a whole.
  static const medium = Duration(milliseconds: 260);

  static const curve = Curves.easeOutCubic;

  /// Whether the user asked the system for less motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  /// Whether continuous ambient indicators (streaming shimmer, pulse, progress)
  /// should animate. Honors OS animation removal while remaining active when
  /// Android accessibility services set `accessibleNavigation`. Defaults to off
  /// under widget tests so `pumpAndSettle` completes unless [animateInTests] is set.
  static bool ambient(BuildContext context, {bool animateInTests = false}) =>
      !MediaQuery.disableAnimationsOf(context) &&
      TickerMode.valuesOf(context).enabled &&
      (animateInTests || WidgetsBinding.instance is WidgetsFlutterBinding);

  /// [value], or no time at all when motion is reduced.
  static Duration duration(BuildContext context, [Duration value = short]) =>
      reduced(context) ? Duration.zero : value;
}
