// 提供整页表单的滚动容器、分节标题与校验：所有字段始终参与校验，未通过时滚动到最靠上的一项。
import 'package:material_ui/material_ui.dart';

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

/// Form fields among the slivers of a page that also holds a long list.
/// Unlike the items of that list they are always built, and so always
/// checked.
class SliverFormFields extends StatelessWidget {
  const SliverFormFields({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    required this.children,
  });

  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// Heads a group of fields or a list, with room for one action.
class FormSectionHeader extends StatelessWidget {
  const FormSectionHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 28, 12, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ?action,
      ],
    ),
  );
}
