// 管理角色搜索框的柔和凹槽质感、焦点光晕与清空交互，并向页面报告查询变更。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

/// Owns the search field's controller, focus, and lifecycle.
///
/// The page wires [onQueryChanged] to its view model; this widget only handles
/// text input and its own clear affordance.
class LibrarySearchField extends StatefulWidget {
  const LibrarySearchField({
    super.key,
    required this.onQueryChanged,
    this.query = '',
    this.onSubmitted,
  });

  final ValueChanged<String> onQueryChanged;
  final String query;
  final VoidCallback? onSubmitted;

  @override
  State<LibrarySearchField> createState() => _LibrarySearchFieldState();
}

class _LibrarySearchFieldState extends State<LibrarySearchField> {
  late final _controller = TextEditingController(text: widget.query);
  final _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted && _focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  @override
  void didUpdateWidget(covariant LibrarySearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.query) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onQueryChanged('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final nyx = context.nyx;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    return AnimatedContainer(
      duration: duration,
      curve: NyxMotion.curve,
      decoration: BoxDecoration(
        color: _focused ? nyx.surface : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _focused ? nyx.accent : nyx.border.withValues(alpha: 0.85),
          width: _focused ? 1.2 : 0.75,
        ),
      ),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => TextField(
          controller: _controller,
          focusNode: _focus,
          textAlignVertical: TextAlignVertical.center,
          textInputAction: TextInputAction.search,
          onChanged: widget.onQueryChanged,
          onSubmitted: (_) {
            _focus.unfocus();
            widget.onSubmitted?.call();
          },
          onTapOutside: (_) => _focus.unfocus(),
          decoration: InputDecoration(
            hintText: NyxStrings.tr(context, '搜索角色', 'Search characters'),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 36,
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 34,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: ExcludeSemantics(
              child: Icon(
                Icons.search_rounded,
                size: 18,
                color: _focused ? nyx.accent : colors.onSurfaceVariant,
              ),
            ),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: NyxStrings.tr(context, '清空搜索', 'Clear search'),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: _clear,
                    icon: const Icon(Icons.close_rounded, size: 17),
                  ),
          ),
        ),
      ),
    );
  }
}
