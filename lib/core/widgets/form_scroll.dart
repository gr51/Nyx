// 提供整页表单的滚动容器与校验：所有字段始终参与校验，未通过时滚动到最靠上的一项。
import 'package:flutter/widgets.dart';

import 'nyx_motion.dart';

/// Validates every field of [form]. When some fail, brings the topmost of
/// them into view and returns false.
bool validateAndReveal(BuildContext context, FormState form) {
  final invalid = form.validateGranularly();
  if (invalid.isEmpty) return true;
  BuildContext? top;
  var topY = double.infinity;
  for (final field in invalid) {
    final box = field.context.findRenderObject();
    if (box is! RenderBox || !box.attached) continue;
    final y = box.localToGlobal(Offset.zero).dy;
    if (y < topY) {
      topY = y;
      top = field.context;
    }
  }
  if (top != null) {
    Scrollable.ensureVisible(
      top,
      alignment: 0.1,
      duration: NyxMotion.duration(context, NyxMotion.medium),
      curve: NyxMotion.curve,
    );
  }
  return false;
}

/// A page of form fields. Unlike a list it builds all of them, so a field
/// scrolled out of view is still checked with the rest.
class FormScrollView extends StatelessWidget {
  const FormScrollView({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}
