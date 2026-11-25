// 管理角色搜索框的文本、焦点与清空交互，并向页面报告查询变更。
import 'package:material_ui/material_ui.dart';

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
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) => TextField(
        controller: _controller,
        focusNode: _focus,
        textInputAction: TextInputAction.search,
        onChanged: widget.onQueryChanged,
        onSubmitted: (_) {
          _focus.unfocus();
          widget.onSubmitted?.call();
        },
        onTapOutside: (_) => _focus.unfocus(),
        decoration: InputDecoration(
          hintText: '搜索角色',
          prefixIcon: ExcludeSemantics(
            child: Icon(Icons.search_rounded, color: colors.onSurfaceVariant),
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空搜索',
                  onPressed: _clear,
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
    );
  }
}
